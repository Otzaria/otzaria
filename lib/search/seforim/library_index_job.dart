// The library index off the UI isolate: what the index in a folder still
// needs ([prepareLibraryIndex]), and the one job that brings it to the
// database it stands beside ([LibraryIndexJob]): book by book, so that a first
// build that stopped goes on where it was, and searches run meanwhile.
import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

import 'package:ffi/ffi.dart';
import 'package:meta/meta.dart';
import 'package:otzaria_search/otzaria_search.dart';
import 'package:otzaria_search/seforim_db.dart';

import 'app_sql_connection.dart';

/// What a library index needs for the seforim.db beside it.
class LibraryIndexNeeds {
  const LibraryIndexNeeds({
    this.build = false,
    this.update = false,
    this.lost = false,
    this.staleBooks = const {},
    this.toWrite = const {},
    this.fingerprint = '',
  });

  /// The first build is not finished, or most of the books changed: work the
  /// user starts and sees (the indexing run), never an open.
  final bool build;

  /// A few books or the book order changed: brought up to date behind the
  /// open index, unless the user turned the automatic updates off.
  final bool update;

  /// No [build] started yet since an index this version cannot read was here.
  final bool lost;

  /// Books whose lines in the index are not their lines in seforim.db: a hit
  /// in one could open another line, so searches leave them out.
  final Set<int> staleBooks;

  /// Books to write: the [staleBooks] seforim.db still has, and new ones.
  final Set<int> toWrite;

  /// The database this was read from ([libraryFingerprint]).
  final String fingerprint;

  @override
  String toString() =>
      'build: $build, update: $update, to write: ${toWrite.length}, '
      'stale: ${staleBooks.length}';
}

/// seforim.db changed while its books were read.
class LibraryDatabaseChanged implements Exception {
  const LibraryDatabaseChanged();
  @override
  String toString() => 'seforim.db changed while it was being indexed';
}

/// The engine's stamp of a database file (`db` of the index payload).
String libraryFingerprint(String dbPath) {
  final s = File(dbPath).statSync();
  return '${s.size}|${s.modified.toUtc().toIso8601String()}';
}

/// The keys of the index payload: the engine's, and this app's [_lineIds],
/// [_format] and [_lost].
const _lines = 'lines',
    _database = 'db',
    _books = 'books',
    _order = 'order',
    _lineIds = 'line_ids',
    _format = 'format',
    _lost = 'lost';

/// Checks the index in [dir] against the database, on another isolate, and
/// leaves an index there that opens: an empty one in place of none, or of one
/// this version cannot use. [order]: the app's book order.
Future<LibraryIndexNeeds> prepareLibraryIndex(
  String dbPath,
  String dir,
  IndexOptions options,
  List<int> order,
) => Isolate.run(() {
  final db = LibraryIndexSource(dbPath, order);
  try {
    return _needsOf(_usablePayload(dir, options, db), db);
  } finally {
    db.close();
  }
});

/// [prepareLibraryIndex] for an index that is open, by its [info]: another
/// handle on its folder would stop its merge when it closes. Null when
/// another program replaced the index by one this version cannot use.
Future<LibraryIndexNeeds?> openLibraryIndexNeeds(
  String dbPath,
  IndexInfo info,
  IndexOptions options,
  List<int> order,
) => Isolate.run(() {
  final payload = _payloadOf(info, options);
  if (payload == null) return null;
  final db = LibraryIndexSource(dbPath, order);
  try {
    return _needsOf(payload, db);
  } finally {
    db.close();
  }
});

/// The payload of the index in [dir], made anew when it has none to use; null
/// while another program builds it.
Map<String, dynamic>? _usablePayload(
  String dir,
  IndexOptions options,
  LibraryIndexSource db,
) {
  final payload = _readPayload(dir, options);
  if (payload != null) return payload;
  final UpdateLock lock;
  try {
    lock = UpdateLock.take(dir, owner: indexBuilderLockOwner);
  } on SeforimEngineException catch (e) {
    if (isEngineBusy(e)) return null;
    rethrow;
  }
  try {
    final lost = SeforimIndex.exists(dir) ? '"$_lost":1,' : '';
    final empty = _parse(
      '{$lost"$_lines":0,"$_database":"","notes":${db.hasNotes ? 1 : 0},'
      '$noteLayoutPayload,"$_format":"$indexSchemaVersion","$_books":{}}',
    )!;
    final index = SeforimIndex.create(dir, options);
    try {
      _commit(index, empty);
    } finally {
      index.close();
    }
    return empty;
  } finally {
    lock.release();
  }
}

/// The payload of an index this version reads; null for none, one another
/// program builds, or one of another format or other options, or one that does
/// not tell which books it holds.
Map<String, dynamic>? _readPayload(String dir, IndexOptions options) {
  if (!SeforimIndex.exists(dir)) return null;
  final SeforimIndex index;
  try {
    index = SeforimIndex.openReadOnly(dir);
  } on SeforimEngineException catch (e) {
    if (!isUnusableIndexError(e)) rethrow;
    return null;
  }
  try {
    return _payloadOf(index.info(), options);
  } finally {
    index.close();
  }
}

Map<String, dynamic>? _payloadOf(IndexInfo info, IndexOptions options) {
  if (info.positions != options.positions ||
      info.keepMarks != options.keepMarks ||
      info.textParts != options.textParts ||
      info.oldNoteLayout) {
    return null;
  }
  final payload = _parse(info.payload);
  if (payload == null ||
      payload.containsKey('chunk_keys') ||
      payload[_books] == null) {
    return null;
  }
  // the engine opens an index of another format, and finds wrongly in it
  final format = payload[_format] ?? indexSchemaVersion;
  return format == indexSchemaVersion ? payload : null;
}

/// Whether [e], of opening an index, says that its files are damaged or of
/// another format: not that they cannot be read now (locked, no permission).
bool isUnusableIndexError(Object e) => switch (e) {
  SeforimEngineException(
    errorKind: EngineErrorKind.busy || EngineErrorKind.passing,
  ) ||
  FileSystemException() => false,
  _ => true,
};

Map<String, dynamic>? _parse(String? payload) {
  if (payload == null || payload.isEmpty) return null;
  try {
    final json = jsonDecode(payload);
    return json is Map<String, dynamic> && json[_lines] is int ? json : null;
  } on FormatException {
    return null;
  }
}

LibraryIndexNeeds _needsOf(
  Map<String, dynamic>? payload,
  LibraryIndexSource db,
) {
  final fingerprint = db.fingerprint();
  final hashes = db.bookContentHashes();
  if (payload == null) {
    // what is there is another program's half-built index
    return LibraryIndexNeeds(
      build: true,
      staleBooks: hashes.keys.toSet(),
      toWrite: hashes.keys.toSet(),
      fingerprint: fingerprint,
    );
  }
  final books = payload[_books] as Map<String, dynamic>;
  // Kitvei HaKodesh records the database it wrote, but not the line ids
  final checked = (payload[_lineIds] as Map?)?[_database] == fingerprint;
  if (payload[_database] == fingerprint && checked) {
    return LibraryIndexNeeds(
      update: payload[_order] != db.orderStamp,
      fingerprint: fingerprint,
    );
  }
  final stale = {
    for (final MapEntry(:key, :value) in books.entries)
      if ((value as List).first != hashes[int.parse(key)]) int.parse(key),
    // a job of this database marked these books in its first commit
    if (!checked) ..._renumberedBooks(payload, db),
  };
  final toWrite = {
    for (final id in hashes.keys)
      if (stale.contains(id) || !books.containsKey('$id')) id,
  };
  final build = payload[_database] == '' || toWrite.length * 2 > hashes.length;
  return LibraryIndexNeeds(
    build: build,
    update: !build,
    lost: build && payload.containsKey(_lost),
    staleBooks: stale,
    toWrite: toWrite,
    fingerprint: fingerprint,
  );
}

/// Indexed books whose lines have other ids now. `book.contentHash` does not
/// cover line ids, and a hit is a line id.
Set<int> _renumberedBooks(Map<String, dynamic> payload, LibraryIndexSource db) {
  final recorded = payload[_lineIds] as Map<String, dynamic>?;
  if (recorded == null) return const {};
  final keys = db.lineIdKeys;
  return {
    for (final key in (payload[_books] as Map<String, dynamic>).keys)
      if (recorded[key] case final int was when was != keys[int.parse(key)])
        int.parse(key),
  };
}

void _commit(SeforimIndex index, Map<String, dynamic> payload) {
  final writer = index.openWriter(heapBytes: 30000000, threads: 1);
  try {
    writer.commit(jsonEncode(payload));
  } finally {
    writer.close();
  }
}

/// seforim.db as the index job reads it: one state of the database from start
/// to end, and the app's book order.
class LibraryIndexSource extends SeforimSqlDb {
  LibraryIndexSource(String path, this._appOrder, {this.beforeBook})
    : super(path, openAppSeforimConnection);

  final List<int> _appOrder;

  /// Called before each book is read; may block (a pause) or throw.
  final void Function()? beforeBook;

  /// The engine indexes a row it cannot decode as an empty line. With more of
  /// them than this the database itself is broken, and an index of its remains
  /// is no answer.
  static const _maxDamagedRows = 100;
  int _damagedRows = 0;

  bool _released = false;
  late final String _fingerprint = super.fingerprint();

  /// The database of the whole job; throws when the file is another one now.
  @override
  String fingerprint() {
    final read = _fingerprint;
    if (!_released && super.fingerprint() != read) {
      throw const LibraryDatabaseChanged();
    }
    return read;
  }

  /// Closes the database when every line was read; the book lists stay.
  void release() {
    if (_released) return;
    bookContentHashes();
    lineIdKeys;
    orderStamp;
    close();
    _released = true;
  }

  /// A database older than `book.contentHash` has one hash for all its books:
  /// they are written again when it changes.
  late final Map<int, int> _hashes =
      super.bookContentHashes() ??
      {for (final id in _bookIds) id: _fnv(_fingerprint.codeUnits)};

  @override
  Map<int, int> bookContentHashes() => _hashes;

  late final Set<int> _bookIds = {
    for (final r in connection.select('SELECT id FROM book')) r[0] as int,
  };

  /// The number of lines and the line-id key of each book, in one pass over
  /// the line index.
  late final Map<int, (int, int)> _lineTable = {
    for (final r in connection.select(
      'SELECT bookId, COUNT(*), '
      'SUM(id * (lineIndex % 8191 + 1) % 1000000007) '
      'FROM line GROUP BY bookId',
    ))
      r[0] as int: (r[1] as int, r[2] as int),
  };

  /// A number per book that changes when its lines get other ids.
  late final Map<int, int> lineIdKeys = _lineTable.map(
    (id, v) => MapEntry(id, v.$2),
  );

  @override
  Map<int, int> ownBookLineCounts() =>
      _lineTable.map((id, v) => MapEntry(id, v.$1));

  @override
  int bookLineCount(int bookId) => _lineTable[bookId]?.$1 ?? 0;

  /// The app's order, then the books its library does not show.
  late final List<int> _order = () {
    final ours = _appOrder.where(_bookIds.contains).toSet();
    if (ours.length == _bookIds.length) return ours.toList();
    return [
      ...ours,
      for (final id in super.ownBookOrder())
        if (!ours.contains(id)) id,
    ];
  }();

  @override
  List<int> ownBookOrder() => _order;

  /// [ownBookOrder] as the engine stamps it in the payload.
  late final String orderStamp = _fnv(_order).toRadixString(16);

  static int _fnv(List<int> values) {
    var h = 0x811c9dc5;
    for (final v in values) {
      h = ((h ^ (v & 0xffffffff) ^ (v >> 32)) * 0x01000193) & 0xffffffff;
    }
    return h;
  }

  /// The engine asks for the rows of each book after reading it.
  @override
  void clearUnreadable() {
    _damagedRows += unreadableLineIds.length;
    super.clearUnreadable();
  }

  @override
  Iterable<DbLine> bookLines(int bookId) sync* {
    beforeBook?.call();
    fingerprint();
    for (final line in super.bookLines(bookId)) {
      if (_damagedRows + unreadableLineIds.length > _maxDamagedRows) {
        throw const FormatException('too many damaged rows in seforim.db');
      }
      yield line;
    }
  }
}

/// A running build or update of a library index, on its own isolate.
class LibraryIndexJob {
  LibraryIndexJob._(this._control);

  /// [build]: also does the work of [LibraryIndexNeeds.build]; without it the
  /// job ends there with nothing written. [onProgress] counts books.
  /// [onBooksWritten]: a build committed some of its books.
  /// [onCommitted]: every book is written; a merge may still run.
  static LibraryIndexJob start({
    required String dbPath,
    required String dir,
    required IndexOptions options,
    required List<int> order,
    required bool build,
    bool economy = false,
    void Function(IndexBuildProgress progress)? onProgress,
    void Function()? onBooksWritten,
    void Function()? onCommitted,
  }) {
    final job = LibraryIndexJob._(calloc<Uint8>(3))..economy = economy;
    final port = ReceivePort();
    void end(void Function() complete) {
      if (job._ended) return;
      job._ended = true;
      port.close();
      calloc.free(job._control);
      if (!job._released.isCompleted) job._released.complete();
      complete();
    }

    void fail(Object error, StackTrace stack) =>
        end(() => job._done.completeError(error, stack));

    port.listen((message) {
      switch (message) {
        case final IndexBuildProgress progress:
          onProgress?.call(progress);
        case _JobEvent.booksWritten:
          onBooksWritten?.call();
        case _JobEvent.committed:
          onCommitted?.call();
        case _JobEvent.databaseReleased:
          if (!job._released.isCompleted) job._released.complete();
        case final LibraryIndexNeeds left:
          end(() => job._done.complete(left));
        case (final Object error, final String stack):
          fail(error, StackTrace.fromString(stack));
        default: // onExit without an answer
          fail(StateError('the index isolate stopped'), StackTrace.current);
      }
    });
    Isolate.spawn(
      _runJob,
      (
        port.sendPort,
        (
          control: job._control.address,
          dbPath: dbPath,
          dir: dir,
          options: options,
          order: order,
          build: build,
          buildLinesPerCommit: buildLinesPerCommit,
          progressInterval: progressInterval,
        ),
      ),
      onExit: port.sendPort,
      debugName: 'library index',
    ).then<void>((_) {}, onError: fail);
    // an owner that only cancels does not listen
    job._done.future.ignore();
    return job;
  }

  /// The job on the calling isolate, so that [onBook] runs in step with it and
  /// may [cancel] it there.
  @visibleForTesting
  static LibraryIndexNeeds runHere({
    required String dbPath,
    required String dir,
    required IndexOptions options,
    required List<int> order,
    int buildLinesPerCommit = _buildLinesPerCommit,
    void Function(LibraryIndexJob job, IndexBuildProgress progress)? onBook,
  }) {
    final job = LibraryIndexJob._(calloc<Uint8>(3));
    try {
      return _JobRun(
        (
          control: job._control.address,
          dbPath: dbPath,
          dir: dir,
          options: options,
          order: order,
          build: true,
          buildLinesPerCommit: buildLinesPerCommit,
          progressInterval: Duration.zero,
        ),
        (event) {
          if (event is IndexBuildProgress && event.total > 0) {
            onBook?.call(job, event);
          }
        },
      ).run();
    } finally {
      job._ended = true;
      calloc.free(job._control);
    }
  }

  /// Lines per commit of a build: what an interruption can lose.
  @visibleForTesting
  static int buildLinesPerCommit = _buildLinesPerCommit;
  static const _buildLinesPerCommit = 200000;

  /// The owner shows a count: one per book is hundreds a second at small
  /// books. Besides the first and the last book, one per this goes.
  @visibleForTesting
  static Duration progressInterval = const Duration(milliseconds: 100);

  static const _cancelByte = 0, _pauseByte = 1, _economyByte = 2;

  final Pointer<Uint8> _control;
  bool _ended = false;
  final _done = Completer<LibraryIndexNeeds>();
  final _released = Completer<void>();

  /// What the index still needs. [IndexBuildCancelled] after [cancel].
  Future<LibraryIndexNeeds> get done => _done.future;

  /// seforim.db is no longer read and may be replaced.
  Future<void> get databaseReleased => _released.future;

  void _set(int byte, bool on) {
    if (!_ended) _control[byte] = on ? 1 : 0;
  }

  /// Stops at the next book. What was committed stays, and the next job goes
  /// on from it.
  void cancel() => _set(_cancelByte, true);

  /// Holds before the next book.
  set paused(bool value) => _set(_pauseByte, value);

  /// Reads at background priority and rests as long as it works.
  set economy(bool value) => _set(_economyByte, value);
}

enum _JobEvent { booksWritten, committed, databaseReleased }

typedef _JobArguments = ({
  int control,
  String dbPath,
  String dir,
  IndexOptions options,
  List<int> order,
  bool build,
  int buildLinesPerCommit,
  Duration progressInterval,
});

void _runJob((SendPort, _JobArguments) message) {
  final (port, arguments) = message;
  Object answer;
  try {
    answer = _JobRun(arguments, port.send).run();
  } catch (e, stack) {
    answer = (
      e is IndexBuildCancelled || e is LibraryDatabaseChanged
          ? e
          : StateError('$e'),
      '$stack',
    );
  }
  port.send(answer);
}

class _JobRun {
  _JobRun(this._a, this._send) : _control = Pointer.fromAddress(_a.control);

  final _JobArguments _a;
  final void Function(Object event) _send;
  final Pointer<Uint8> _control;
  final _work = Stopwatch(), _sinceProgress = Stopwatch();
  IndexBuildProgress? _heldProgress;
  bool _background = false;
  IndexBuildStage _stage = IndexBuildStage.updating;
  int _written = 0, _total = 0;

  bool _cancelled() => _control[LibraryIndexJob._cancelByte] != 0;

  void _checkCancelled() {
    if (_cancelled()) throw const IndexBuildCancelled();
  }

  LibraryIndexNeeds run() {
    // Kitvei HaKodesh may be updating the same folder
    final lock = takeUpdateLockWaiting(
      _a.dir,
      cancelled: _cancelled,
      onWait: _send,
    );
    final db = LibraryIndexSource(_a.dbPath, _a.order, beforeBook: _beforeBook);
    try {
      final needs = _needsOf(_usablePayload(_a.dir, _a.options, db), db);
      if (needs.build ? !_a.build : !needs.update) return needs;
      db
        ..checkNoteIds()
        ..leanScan(true);
      if (needs.build) {
        _stage = IndexBuildStage.indexing;
        _total = db.bookContentHashes().length;
        _written = _total - needs.toWrite.length;
      } else {
        _total = needs.toWrite.length;
      }
      _write(db);
      return LibraryIndexNeeds(fingerprint: needs.fingerprint);
    } on BookUpdateCancelled {
      throw const IndexBuildCancelled();
    } on SeforimDbReplacedException {
      throw const LibraryDatabaseChanged();
    } finally {
      _setBackground(false);
      db.close();
      lock.release();
    }
  }

  void _write(LibraryIndexSource db) {
    final index = SeforimIndex.open(_a.dir, noMerge: true);
    try {
      final payload = _parse(index.info().payload)!;
      final books = payload[_books] as Map<String, dynamic>;
      // the ids are recorded for all books at once, so a book that still has
      // its old ones is marked as changed in the same commit
      for (final id in _renumberedBooks(payload, db)) {
        final book = books['$id'] as List;
        book[0] = ~(book[0] as int);
      }
      payload[_lineIds] = {
        _database: db.fingerprint(),
        for (final e in db.lineIdKeys.entries) '${e.key}': e.value,
      };
      payload
        ..[_format] = indexSchemaVersion
        ..remove(_lost);
      // until its last commit the job is not at this database; one that stops
      // half-way stays a build, or an update
      payload[_database] = _stage == IndexBuildStage.indexing ? '' : '-';
      _commit(index, payload);
      final builds = _stage == IndexBuildStage.indexing;
      final report = updateChangedBooks(
        index,
        db,
        // the engine logs after each of its commits
        log: builds ? (_) => _send(_JobEvent.booksWritten) : null,
        cancelled: _cancelled,
        linesPerCommit: builds ? _a.buildLinesPerCommit : 20000,
      );
      if (!report.applicable) throw StateError(report.reason);
      db.release();
      _send(_JobEvent.databaseReleased);
      _send(_JobEvent.committed);
      _waitForMerge(index);
      if (report.skipped.isNotEmpty) {
        _markDamaged(index, {for (final line in report.skipped) line.bookId});
      }
    } finally {
      // the wait below may last as long as a merge
      db.close();
      _send(_JobEvent.databaseReleased);
      index.closeAndWait();
    }
  }

  /// A book read with a damaged row counts as changed at the next change of
  /// the database, though its hash is that of the whole text.
  void _markDamaged(SeforimIndex index, Set<int> damaged) {
    final payload = _parse(index.info().payload)!;
    final books = payload[_books] as Map<String, dynamic>;
    for (final id in damaged) {
      final book = books['$id'] as List;
      book[0] = ~(book[0] as int);
    }
    _commit(index, payload);
  }

  /// Polls instead of joining the merge, so that [LibraryIndexJob.cancel]
  /// stops it. Its request is recorded: the next open takes it up again.
  void _waitForMerge(SeforimIndex index) {
    if (!index.backgroundMergeRunning) return;
    _send(const IndexBuildProgress(IndexBuildStage.merging, 0, 0));
    while (index.backgroundMergeRunning) {
      _checkCancelled();
      sleep(const Duration(milliseconds: 50));
    }
    index.waitBackgroundMerge();
  }

  void _beforeBook() {
    _setBackground(_economy());
    _rest(_work.elapsed);
    while (_control[LibraryIndexJob._pauseByte] != 0) {
      if (_heldProgress case final held?) _sendProgress(held, now: true);
      _checkCancelled();
      sleep(const Duration(milliseconds: 100));
    }
    _checkCancelled();
    _sendProgress(IndexBuildProgress(_stage, _written++, _total));
    _work
      ..reset()
      ..start();
  }

  void _sendProgress(IndexBuildProgress progress, {bool now = false}) {
    final last = progress.done + 1 >= progress.total;
    if (!now &&
        !last &&
        _sinceProgress.isRunning &&
        _sinceProgress.elapsed < _a.progressInterval) {
      _heldProgress = progress;
      return;
    }
    _heldProgress = null;
    _sinceProgress
      ..reset()
      ..start();
    _send(progress);
  }

  bool _economy() => _control[LibraryIndexJob._economyByte] != 0;

  void _rest(Duration length) {
    const slice = Duration(milliseconds: 100);
    for (var left = length; left > Duration.zero; left -= slice) {
      if (!_economy() || _cancelled()) return;
      sleep(left < slice ? left : slice);
    }
  }

  void _setBackground(bool on) {
    if (on == _background) return;
    _background = on;
    on
        ? SeforimNative.instance.threadBackgroundBegin()
        : SeforimNative.instance.threadBackgroundEnd();
  }
}
