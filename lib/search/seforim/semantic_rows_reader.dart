// The rows the engine's semantic resolver asks for (`need_rows`): read from
// seforim.db on ONE long-lived helper isolate holding ONE read connection
// (the app's sqlite, never a second library), so a round costs no isolate
// start and no connection open. The helper is reopened only when the
// database path changes, after a failed read, or after [close] (the app
// closes it with the engine before it writes to seforim.db).
import 'dart:async';
import 'dart:isolate';

import 'package:otzaria/data/constants/database_constants.dart';
import 'package:otzaria/search/seforim/app_seforim_db.dart'
    show openAppSeforimConnection;
import 'package:seforim_search/seforim_db.dart' as sdb;
import 'package:seforim_search/seforim_search.dart' as se;

class SemanticRowsReader {
  SemanticRowsReader({String Function()? dbPath})
      : _dbPath = dbPath ?? DatabaseConstants.getDatabasePath;

  /// The app's reader (the semantic port reads through it; the backend
  /// closes it before a write to seforim.db).
  static final instance = SemanticRowsReader();

  final String Function() _dbPath;
  Future<_RowsHelper>? _helper;
  String? _helperPath;

  /// Helpers started so far (a test checks that rounds share one).
  int get helpersStarted => _started;
  int _started = 0;

  /// The resolver's rows of [lineIds], each as stored with its own notes.
  /// A failed read reopens the helper and reads once more.
  Future<List<se.SemanticRow>> read(List<int> lineIds) async {
    if (lineIds.isEmpty) return const [];
    final path = _dbPath();
    try {
      return await (await _helperFor(path)).read(lineIds);
    } catch (_) {
      await close();
      return (await _helperFor(path)).read(lineIds);
    }
  }

  Future<_RowsHelper> _helperFor(String path) async {
    if (_helper != null && _helperPath != path) await close();
    final current = _helper;
    if (current != null) return current;
    _helperPath = path;
    _started++;
    final started = _helper = _RowsHelper.spawn(path);
    try {
      return await started;
    } catch (_) {
      if (identical(_helper, started)) {
        _helper = null;
        _helperPath = null;
      }
      rethrow;
    }
  }

  /// Ends the helper and its connection (the next read starts a new one).
  Future<void> close() async {
    final h = _helper;
    _helper = null;
    _helperPath = null;
    if (h == null) return;
    try {
      (await h).dispose();
    } catch (_) {
      // a helper that never started holds nothing
    }
  }
}

class _RowsHelper {
  _RowsHelper._(this._isolate, this._send);
  final Isolate _isolate;
  final SendPort _send;

  static Future<_RowsHelper> spawn(String path) async {
    final port = ReceivePort();
    final Isolate isolate;
    try {
      isolate = await Isolate.spawn(_rowsHelperMain, (port.sendPort, path),
          errorsAreFatal: false, onExit: port.sendPort, debugName: 'semantic-rows');
    } catch (_) {
      port.close();
      rethrow;
    }
    final first = await port.first;
    if (first is! SendPort) {
      isolate.kill();
      throw StateError('semantic rows: $first');
    }
    return _RowsHelper._(isolate, first);
  }

  Future<List<se.SemanticRow>> read(List<int> lineIds) async {
    final port = ReceivePort();
    _isolate.addOnExitListener(port.sendPort, response: 'the rows helper exited');
    _send.send((lineIds, port.sendPort));
    final reply = await port.first;
    if (reply is List<se.SemanticRow>) return reply;
    throw StateError('semantic rows: $reply');
  }

  void dispose() => _send.send(null);
}

/// The helper: one data source on seforim.db, answering reads until told to stop.
void _rowsHelperMain((SendPort, String) args) {
  final (reply, path) = args;
  final sdb.SeforimSqlDb db;
  try {
    db = sdb.SeforimSqlDb(path, openAppSeforimConnection);
  } catch (e) {
    reply.send('open failed: $e');
    return;
  }
  final requests = RawReceivePort();
  requests.handler = (Object? message) {
    if (message == null) {
      requests.close();
      db.close();
      return;
    }
    if (message is! (List<int>, SendPort)) return;
    final (ids, out) = message;
    try {
      out.send(db.semanticRows(ids));
    } catch (e) {
      out.send('read failed: $e');
    }
  };
  reply.send(requests.sendPort);
}
