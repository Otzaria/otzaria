// seforim-engine branch: the engine's own Otzaria layer
// (package:seforim_search/otzaria_semantic.dart, SeforimSemanticEngineBackend)
// on one long-lived helper isolate. That backend calls the engine
// synchronously over its own SeforimIndex, so it runs here, never on the UI
// isolate: this isolate opens the library index (read-only, beside the
// app's search worker) with the user index attached, and reads line texts
// and the semantic resolver's rows from seforim.db on its own connection.
// The app's SeforimSemanticBackend sends it the open, search, highlight and
// close calls and keeps the host's part (titles, references, snippets).
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:otzaria/search/seforim/app_sql_connection.dart'
    show appSeforimOpener;
import 'package:otzaria/semantic_search/models/semantic_engine_models.dart'
    show SemanticCancelHandle;
import 'package:otzaria/semantic_search/models/semantic_failure.dart';
import 'package:seforim_search/otzaria_semantic.dart' as os;
import 'package:seforim_search/seforim_db.dart' as sdb;
import 'package:seforim_search/seforim_search.dart' as se;

/// The calls the helper isolate runs. Only plain data crosses the isolate
/// boundary (never a closure: its context would carry the host's ports).
sealed class EngineSemanticOp<T> {
  const EngineSemanticOp();
}

class EngineOpen extends EngineSemanticOp<os.SemanticBackendStatus> {
  const EngineOpen(this.request);
  final os.SemanticOpenRequest request;
}

class EngineStatus extends EngineSemanticOp<os.SemanticBackendStatus> {
  const EngineStatus();
}

class EngineDisable extends EngineSemanticOp<void> {
  const EngineDisable();
}

class EngineEndSession extends EngineSemanticOp<void> {
  const EngineEndSession(this.id);
  final String id;
}

class EngineSearch extends EngineSemanticOp<os.SemanticSearchOutcome> {
  const EngineSearch(this.request, this.ranking);
  final os.SemanticSearchRequest request;
  final os.SemanticRankingConfig? ranking;
}

class EngineHighlights extends EngineSemanticOp<List<se.PassageHighlight>> {
  const EngineHighlights(this.query, this.targets);
  final String query;
  final List<se.PassageTarget> targets;
}

Future<Object?> _dispatch(
  os.SeforimSemanticEngineBackend b,
  EngineSemanticOp<Object?> op,
  os.SemanticCancelHandle cancel,
) async {
  switch (op) {
    case EngineOpen(:final request):
      return b.open(request);
    case EngineStatus():
      return b.status();
    case EngineDisable():
      await b.disable();
      return null;
    case EngineEndSession(:final id):
      await b.endResultSession(id);
      return null;
    case EngineSearch(:final request, :final ranking):
      return b.search(request, cancel: cancel, ranking: ranking);
    case EngineHighlights(:final query, :final targets):
      return b.passageHighlights(query, targets, cancel: cancel);
  }
}

/// The helper isolate holding the engine's Otzaria backend.
class EngineSemanticHost {
  EngineSemanticHost._(this._isolate, this._calls, this._exit) {
    // the isolate died (a native crash, an uncaught error): every waiting call fails
    _exit.listen((_) {
      _closed = true;
      _live.remove(this);
      for (final r in _pending.values.toList()) {
        r.send((false, 'seforim semantic host ended', null));
      }
      _pending.clear();
    });
  }

  final _pending = <int, SendPort>{};

  final Isolate _isolate;
  final SendPort _calls;
  final ReceivePort _exit;
  int _next = 0;
  bool _closed = false;

  /// Whether [close] ran (or [closeAll] closed it).
  bool get isClosed => _closed;

  static final _live = <EngineSemanticHost>{};

  /// Closes every host: the app is about to write to seforim.db or the
  /// library index (the next semantic call starts a new host).
  static Future<void> closeAll() async {
    final all = _live.toList();
    _live.clear();
    for (final h in all) {
      await h.close();
    }
  }

  /// Starts the isolate on the library index at [indexDir], the user index
  /// at [userIndexDir] (attached when present) and seforim.db at [dbPath].
  static Future<EngineSemanticHost> spawn({
    required String indexDir,
    required String? userIndexDir,
    required String dbPath,
  }) async {
    final ready = ReceivePort();
    final exit = ReceivePort();
    final isolate = await Isolate.spawn(
      _main,
      (ready.sendPort, indexDir, userIndexDir, dbPath),
      debugName: 'seforim-semantic',
      onExit: exit.sendPort,
      onError: exit.sendPort,
    );
    final first = await ready.first;
    ready.close();
    if (first is! SendPort) {
      isolate.kill(priority: Isolate.immediate);
      exit.close();
      final (Object e, String st) = first as (Object, String);
      Error.throwWithStackTrace(e, StackTrace.fromString(st));
    }
    return EngineSemanticHost._(isolate, first, exit).._register();
  }

  void _register() => _live.add(this);

  /// Runs [call] on the isolate; [cancel] (when given) is forwarded.
  Future<T> run<T>(EngineSemanticOp<T> op, {SemanticCancelHandle? cancel}) async {
    if (_closed) throw StateError('seforim semantic host closed');
    final id = _next++;
    final reply = ReceivePort();
    _pending[id] = reply.sendPort;
    _calls.send((id, op, reply.sendPort));
    final off = cancel?.onCancel(() => _calls.send(('cancel', id)));
    final Object? r;
    try {
      r = await reply.first;
    } finally {
      _pending.remove(id);
      reply.close();
      off?.call();
    }
    final (bool ok, Object? value, String? st) = r as (bool, Object?, String?);
    if (ok) return value as T;
    final error = value is os.SemanticFailure
        ? SemanticFailure(
            SemanticFailureKind.values.asNameMap()[value.kind.name] ?? SemanticFailureKind.internal,
            value.message,
          )
        : value is String
        ? StateError(value)
        : value!;
    Error.throwWithStackTrace(error, StackTrace.fromString(st ?? ''));
  }

  /// Closes the backend (its vectors, model and index) and ends the isolate.
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _live.remove(this);
    final done = ReceivePort();
    _calls.send(('close', done.sendPort));
    await done.first.timeout(const Duration(seconds: 10), onTimeout: () => null);
    done.close();
    _isolate.kill(priority: Isolate.immediate);
    _exit.close();
  }

  static Future<void> _main((SendPort, String, String?, String) args) async {
    final (ready, indexDir, userIndexDir, dbPath) = args;
    final calls = ReceivePort();
    final se.SeforimIndex index;
    se.SeforimIndex? user;
    final sdb.SeforimSqlDb db;
    try {
      index = se.SeforimIndex.open(indexDir);
      if (userIndexDir != null && Directory(userIndexDir).existsSync()) {
        try {
          user = se.SeforimIndex.openUser(userIndexDir);
          index.attachUserIndex(user);
        } catch (_) {
          user = null; // no user index: library lines only, as a search without one
        }
      }
      db = appSeforimOpener(dbPath)() as sdb.SeforimSqlDb;
    } catch (e, st) {
      ready.send((e, st.toString()));
      return;
    }
    const userBase = 1 << 51;
    bool isUser(int id) => id >= userBase && id < 2 * userBase;
    Map<int, Uint8List> texts(List<int> ids) {
      final lib = [for (final id in ids) if (!isUser(id)) id];
      final usr = [for (final id in ids) if (isUser(id)) id];
      final out = <int, Uint8List>{
        for (final e in db.lineTexts(lib).entries) e.key: utf8.encode(e.value),
      };
      final u = user;
      if (usr.isNotEmpty && u != null) {
        final t = index.lineTexts(usr);
        for (var i = 0; i < usr.length; i++) {
          if (t[i] case final x?) out[usr[i]] = utf8.encode(x);
        }
      }
      return out;
    }

    final backend = os.SeforimSemanticEngineBackend(
      index,
      texts: texts,
      rows: db.semanticRows,
    );
    final cancels = <int, os.SemanticCancelHandle>{};
    ready.send(calls.sendPort);
    // calls run one at a time, in order (the backend's sessions are not
    // shared); a cancel is handled at once, between the engine's steps
    var queue = Future<void>.value();
    calls.listen((m) {
      if (m case ('cancel', final int id)) {
        cancels[id]?.cancel();
      } else if (m case ('close', final SendPort done)) {
        queue = queue.then((_) async {
          try {
            await backend.disable();
            user?.close();
            index.close();
            db.close();
          } catch (_) {}
          done.send(null);
          calls.close();
        });
      } else if (m case (final int id, final EngineSemanticOp<Object?> op, final SendPort reply)) {
        final cancel = cancels[id] = os.SemanticCancelHandle();
        queue = queue.then((_) async {
          try {
            final v = await _dispatch(backend, op, cancel);
            try {
              reply.send((true, v, null));
            } catch (e) {
              reply.send((false, 'result not sendable: $e', null));
            }
          } catch (e, st) {
            try {
              reply.send((false, e, st.toString()));
            } catch (_) {
              reply.send((false, '$e', st.toString()));
            }
          } finally {
            cancels.remove(id);
          }
        });
      }
    });
  }
}
