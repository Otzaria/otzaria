// Reads of many lines of seforim.db, away from the isolate that asks.
import 'dart:async';
import 'dart:collection';
import 'dart:io' show Platform;
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:otzaria/data/data_providers/db_read_worker.dart';
import 'package:otzaria_search/seforim_db.dart';

import 'app_sql_connection.dart';

enum _Read { texts, notes, sections }

/// A few isolates, each with its own connection, that share a read between
/// them. They start with the first read and end when none came for a while, at
/// [close], or when [DbReadWorker] releases seforim.db (it waits for them).
class SeforimLineReaders {
  SeforimLineReaders(this.path);

  final String path;

  static final _most = Platform.isAndroid || Platform.isIOS
      ? 2
      : (Platform.numberOfProcessors - 2).clamp(1, 4);

  /// Fewer lines than this are not worth another reader.
  static const _linesOfOne = 250;
  static const _idle = Duration(seconds: 1);

  final _readers = <_Reader>[];
  Timer? _end;
  int _running = 0;
  bool _closed = false;

  Future<Map<int, String>> texts(List<int> ids) async {
    final parts = await _read<List<String?>>(_Read.texts, ids);
    return {
      for (final (ids, texts) in parts)
        for (final (i, id) in ids.indexed) id: ?texts[i],
    };
  }

  Future<Map<int, List<LineNote>>> notes(List<int> ids) async => {
    for (final (_, notes) in await _read<Map<int, List<LineNote>>>(
      _Read.notes,
      ids,
    ))
      ...notes,
  };

  Future<Map<int, int>> sections(List<int> ids) async => {
    for (final (ids, sections) in await _read<Int64List>(_Read.sections, ids))
      for (var i = 0; i < ids.length; i++)
        if (sections[i] >= 0) ids[i]: sections[i],
  };

  /// [ids] in parts, each with its answer.
  Future<List<(Int64List, T)>> _read<T>(_Read what, List<int> ids) async {
    if (_closed) throw StateError('seforim.db is closed');
    if (DbReadWorker.isReleased) _release();
    _end?.cancel();
    _readers.removeWhere((reader) => reader.ended);
    final count = (ids.length / _linesOfOne).ceil().clamp(1, _most);
    while (_readers.length < count) {
      _readers.add(_Reader(path));
    }
    final size = (ids.length / count).ceil();
    final parts = [
      for (var at = 0; at < ids.length; at += size)
        Int64List(min(size, ids.length - at))
          ..setRange(0, min(size, ids.length - at), ids, at),
    ];
    _running++;
    try {
      final answers = await Future.wait([
        for (final (i, part) in parts.indexed) _readers[i].read(what, part),
      ]);
      return [for (final (i, part) in parts.indexed) (part, answers[i] as T)];
    } finally {
      if (--_running == 0) _end = Timer(_idle, _release);
    }
  }

  void close() {
    _closed = true;
    _release();
  }

  /// The readers end after what they were already asked for.
  void _release() {
    _end?.cancel();
    for (final reader in _readers) {
      reader.close();
    }
    _readers.clear();
  }
}

class _Reader {
  _Reader(String path) {
    _answers.listen((message) {
      if (message is SendPort) {
        _requests = message;
        _early.forEach(message.send);
        return;
      }
      final (answer, error) = message as (Object?, RemoteError?);
      final waiting = _waiting.removeFirst();
      error == null
          ? waiting.complete(answer)
          : waiting.completeError(error, error.stackTrace);
    });
    DbReadWorker.runMetadataOnFreshIsolate<void>(
      _serving(path, _answers.sendPort),
    ).then(
      (_) => _ended(StateError('the reader has ended')),
      onError: _ended,
    );
  }

  final _answers = ReceivePort();
  final _waiting = Queue<Completer<Object?>>();
  final _early = <Object?>[];
  SendPort? _requests;
  bool ended = false;

  Future<Object?> read(_Read what, Int64List ids) {
    final waiting = Completer<Object?>();
    _waiting.add(waiting);
    _send((what, ids));
    return waiting.future;
  }

  void close() => _send(null);

  void _send(Object? message) {
    final requests = _requests;
    requests == null ? _early.add(message) : requests.send(message);
  }

  void _ended(Object error, [StackTrace? stackTrace]) {
    ended = true;
    _answers.close();
    for (final waiting in _waiting) {
      waiting.completeError(error, stackTrace);
    }
    _waiting.clear();
  }

  // static: the returned function goes to another isolate, without this object
  static Future<void> Function() _serving(String path, SendPort answers) =>
      () async {
        final db = SeforimSqlDb(path, openAppSeforimConnection);
        final requests = ReceivePort();
        try {
          answers.send(requests.sendPort);
          await for (final message in requests) {
            if (message == null) break;
            final (what, ids) = message as (_Read, Int64List);
            try {
              answers.send((_answer(db, what, ids), null));
            } catch (error, stackTrace) {
              answers.send((null, RemoteError('$error', '$stackTrace')));
            }
          }
        } finally {
          requests.close();
          db.close();
        }
      };

  static Object _answer(SeforimSqlDb db, _Read what, Int64List ids) {
    switch (what) {
      case _Read.texts:
        final texts = db.lineTexts(ids);
        return [for (final id in ids) texts[id]];
      case _Read.notes:
        return db.lineNoteRows(ids);
      case _Read.sections:
        final sections = db.sectionsOf(ids);
        return Int64List.fromList([for (final id in ids) sections[id] ?? -1]);
    }
  }
}
