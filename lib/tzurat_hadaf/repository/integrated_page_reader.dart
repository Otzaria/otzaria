import 'dart:async';
import 'dart:ffi';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:otzaria/migration/database/line_content_codec.dart';
import 'package:otzaria/text_display/models/text_display_profile.dart';
import 'package:tzurat_hadaf/tzurat_hadaf.dart';

import '../utils/daf_page_text_profile.dart';
import 'daf_source_coverage.dart';
import 'integrated_page_database.dart';

/// המסד השתנה מאז שהקורא קרא את האינדקס: הקורא אינו שמיש עוד.
class IntegratedLibraryChangedError extends StateError {
  IntegratedLibraryChangedError()
    : super('Official library changed while fixed pages are open');
}

/// קורא מתמשך של seforim.db ב-isolate משלו: חיבור אחד, משפטים מוכנים ומפענח
/// zstd שנטען פעם אחת. כל קריאה אחרי האינדקס נדחית אם המסד השתנה מאז.
class IntegratedPageReader {
  IntegratedPageReader._(this._commands, this._port);

  final SendPort _commands;
  final RawReceivePort _port;
  final _pending = <int, Completer<Object?>>{};
  final _closed = Completer<void>();
  int _next = 0;
  bool _closing = false;

  bool get isClosed => _closing;

  /// libzstd ל-worker בבדיקות: החלפת [LineContentCodec.openLibrary] אינה עוברת
  /// ל-isolate חדש, וה-worker היה מחפש את הספרייה של האפליקציה.
  @visibleForTesting
  static String? debugZstdLibraryPath;

  static Future<IntegratedPageReader> spawn(String path) async {
    final ready = Completer<SendPort>();
    late final IntegratedPageReader reader;
    final port = RawReceivePort();
    port.handler = (Object? message) {
      switch (message) {
        case final SendPort commands when !ready.isCompleted:
          ready.complete(commands);
        case (final int id, final Object? result, null):
          reader._pending.remove(id)?.complete(result);
        case (final int id, final Object error, final String stack):
          reader._pending
              .remove(id)
              ?.completeError(error, StackTrace.fromString(stack));
        case null:
          // היציאה של ה-isolate: החיבור נסגר.
          if (!ready.isCompleted) {
            ready.completeError(StateError('Fixed-page reader failed'));
          } else {
            reader._exited();
          }
        case [final Object error, final Object? stack]:
          if (!ready.isCompleted) {
            ready.completeError(error, StackTrace.fromString('$stack'));
          }
      }
    };
    try {
      await Isolate.spawn(
        _main,
        (port.sendPort, path, debugZstdLibraryPath),
        onExit: port.sendPort,
        onError: port.sendPort,
        errorsAreFatal: true,
        debugName: 'fixed-page-reader',
      );
    } catch (_) {
      port.close();
      rethrow;
    }
    final SendPort commands;
    try {
      commands = await ready.future;
    } catch (_) {
      port.close();
      rethrow;
    }
    return reader = IntegratedPageReader._(commands, port);
  }

  void _exited() {
    _closing = true;
    _port.close();
    for (final completer in _pending.values) {
      completer.completeError(StateError('Fixed-page reader closed'));
    }
    _pending.clear();
    if (!_closed.isCompleted) _closed.complete();
  }

  Future<T> _request<T>(_Request request) async {
    if (_closing) throw StateError('Fixed-page reader closed');
    final id = _next++;
    final completer = _pending[id] = Completer<Object?>();
    _commands.send((id, request));
    return await completer.future as T;
  }

  /// האינדקס, מתמונת המצב שכל הקריאות הבאות נבדקות מולה.
  Future<IntegratedPageIndex?> index() => _request(const _Index());

  Future<void> checkVersion() => _request(const _CheckVersion());

  Future<Map<String, List<DafCoveredSource>>> editionSources(
    String editionId,
    int format,
  ) => _request(_EditionSources(editionId, format));

  Future<LoadedIntegratedPage> loadPage(DafPageRef ref) =>
      _request(_LoadPage(ref));

  /// העמוד המאומת לפי [profile], בלי להעביר אותו שוב ל-isolate.
  Future<DafPage> profiledPage(
    DafPageRef ref,
    TextDisplayProfile profile,
    Map<int, List<DafDivineWord>> divineNames,
  ) => _request(_Profile(ref, profile, divineNames));

  Future<Uint8List> loadFont(String editionId, String name, String sha256) =>
      _request(_Font(editionId, name, sha256));

  /// מוותר על העמודים המפוענחים שב-isolate.
  Future<void> trim() => _request(const _Trim());

  /// מסיים את הבקשות שכבר נשלחו וסוגר את החיבור; מסתיים כשקובץ המסד שוחרר.
  Future<void> close() {
    if (!_closing) {
      _closing = true;
      _commands.send(null);
    }
    return _closed.future;
  }
}

sealed class _Request {
  const _Request();
}

class _Index extends _Request {
  const _Index();
}

class _CheckVersion extends _Request {
  const _CheckVersion();
}

class _EditionSources extends _Request {
  const _EditionSources(this.editionId, this.format);
  final String editionId;
  final int format;
}

class _LoadPage extends _Request {
  const _LoadPage(this.ref);
  final DafPageRef ref;
}

class _Profile extends _Request {
  const _Profile(this.ref, this.profile, this.divineNames);
  final DafPageRef ref;
  final TextDisplayProfile profile;
  final Map<int, List<DafDivineWord>> divineNames;
}

class _Trim extends _Request {
  const _Trim();
}

class _Font extends _Request {
  const _Font(this.editionId, this.name, this.sha256);
  final String editionId, name, sha256;
}

void _main((SendPort, String, String?) args) {
  final (reply, path, zstd) = args;
  if (zstd != null) {
    // ignore: invalid_use_of_visible_for_testing_member
    LineContentCodec.openLibrary = () => DynamicLibrary.open(zstd);
  }
  final IntegratedConnection db;
  try {
    db = IntegratedConnection.open(path, persistent: true);
  } catch (error, stack) {
    reply.send([error, '$stack']);
    return;
  }
  final worker = _Worker(db);
  final commands = RawReceivePort();
  commands.handler = (Object? message) {
    if (message case (final int id, final _Request request)) {
      try {
        reply.send((id, worker.handle(request), null));
      } catch (error, stack) {
        try {
          reply.send((id, error, '$stack'));
        } on Object {
          // שגיאה שאינה ניתנת להעברה (למשל עם משאב טבעי) מועברת כטקסט.
          reply.send((id, StateError('$error'), '$stack'));
        }
      }
      return;
    }
    commands.close();
    db.close();
    Isolate.exit();
  };
  reply.send(commands.sendPort);
}

class _Worker {
  _Worker(this.db);
  final IntegratedConnection db;
  int? _version;
  final _anchored = <String, List<DafCoveredSource>>{};
  final _pages = <String, DafPage>{};
  static const _keptPages = 8;

  Object? handle(_Request request) {
    if (request is _Trim) {
      _pages.clear();
      return null;
    }
    if (request is _CheckVersion) return _handle(request);
    return db.read(() => _handle(request));
  }

  Object? _handle(_Request request) {
    if (request is _Index) {
      _anchored.clear();
      _pages.clear();
      _version = db.dataVersion;
      return readIntegratedIndexFrom(db);
    }
    if (_version != db.dataVersion) {
      throw IntegratedLibraryChangedError();
    }
    return switch (request) {
      _Index() || _Trim() || _CheckVersion() => null,
      _EditionSources(:final editionId, :final format) => _sources(
        editionId,
        format,
      ),
      _LoadPage(:final ref) => _load(ref),
      _Profile(:final ref, :final profile, :final divineNames) =>
        applyDafTextProfile(
          _pages[_key(ref)] ?? _load(ref).page,
          profile,
          divineNames: divineNames,
        ),
      _Font(:final editionId, :final name, :final sha256) =>
        loadIntegratedFontFrom(db, editionId, name, sha256),
    };
  }

  Map<String, List<DafCoveredSource>> _sources(String editionId, int format) {
    final sources = readEditionSourcesFrom(db, editionId, format);
    if (format == 2) _anchored.addAll(sources);
    return sources;
  }

  static String _key(DafPageRef ref) =>
      DafSourceCoverage.pageKey(ref.tract, ref.page);

  LoadedIntegratedPage _load(DafPageRef ref) {
    final key = _key(ref);
    final loaded = loadIntegratedPageFrom(db, ref, anchored: _anchored[key]);
    _pages.remove(key);
    _pages[key] = loaded.page;
    while (_pages.length > _keptPages) {
      _pages.remove(_pages.keys.first);
    }
    return loaded;
  }
}
