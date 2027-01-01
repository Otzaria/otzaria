part of 'db_read_worker.dart';

/// שגיאה שה-worker החזיר, עם ה-stack מה-isolate שבו נזרקה.
class _WorkerReadError extends StateError {
  _WorkerReadError(super.message, this.stack);

  factory _WorkerReadError.from(Map<dynamic, dynamic> result) =>
      _WorkerReadError(
        result['error'].toString(),
        switch (result['stack']) {
          final String stack => StackTrace.fromString(stack),
          _ => null,
        },
      );

  final StackTrace? stack;
}

/// SQLITE_CORRUPT או SQLITE_NOTADB. השגיאה חוצה את ה-isolate כטקסט, ולכן
/// הקוד נקרא מתוך "SqliteException(N)".
bool _isCorruptDatabaseError(String message) {
  final match = RegExp(r'SqliteException\((\d+)\)').firstMatch(message);
  final code = match == null ? null : int.parse(match.group(1)!);
  return code != null && const {11, 26}.contains(code & 0xFF);
}

class _DeferredLifecycle {
  _DeferredLifecycle() {
    completer.future.ignore();
  }

  bool closed = false;
  bool suspended = false;
  bool mustClose = false;
  final completer = Completer<Object?>();
}

class _WorkerSlot {
  _WorkerSlot(this.name);

  final String name;
  DbReadWorker? instance;
  Future<DbReadWorker>? spawnFuture;
  bool stalled = false;
  final Set<_ReadReservation> reads = {};
  int pendingBytes = 0;
}

class _ReadReservation {
  const _ReadReservation(this.bytes);

  final int bytes;
}

class _FallbackWaiter {
  _FallbackWaiter(this.bytes);

  final int bytes;
  final Completer<void> completer = Completer<void>();
}

int _requestBytes(Object? value) {
  var bytes = 256;
  void count(Object? value) {
    if (bytes > DbReadWorker.maxPendingRequestBytes) return;
    bytes += 32;
    if (value is String) {
      bytes += value.length * 2;
    } else if (value is Map) {
      for (final entry in value.entries) {
        count(entry.key);
        count(entry.value);
        if (bytes > DbReadWorker.maxPendingRequestBytes) break;
      }
    } else if (value is Iterable) {
      for (final item in value) {
        count(item);
        if (bytes > DbReadWorker.maxPendingRequestBytes) break;
      }
    }
  }

  count(value);
  return bytes;
}

class _BatchItem {
  _BatchItem(this.method, this.args);

  final String method;
  final Map<String, Object?> args;
  final Completer<Object?> completer = Completer<Object?>();
}

class _Bootstrap {
  const _Bootstrap({
    required this.mainSendPort,
    required this.queryCache,
    this.bookReadCheckpointPort,
    this.lifecycleRecoveryCheckpointPort,
    this.setUpForTesting,
    this.cacheKib,
  });

  final SendPort mainSendPort;
  final Map<String, Map<String, String>> queryCache;
  final SendPort? bookReadCheckpointPort;
  final SendPort? lifecycleRecoveryCheckpointPort;
  final void Function()? setUpForTesting;

  // קריאת ספר שלם נוגעת בכל דף פעם אחת; מטמון גדול רק מחזיק זיכרון.
  final int? cacheKib;
}

class _Suspended implements Exception {
  const _Suspended();
}

BookTextKey _bookTextKey(Map<String, Object?> args) =>
    (id: args['bookId'] as int, title: args['title'] as String);

/// ספרים שנפתרו כבר על החיבור הנוכחי; מתנקה בכל סגירה.
const _maxResolvedBooks = 4096;

void _workerMain(_Bootstrap bootstrap) {
  bootstrap.setUpForTesting?.call();
  QueryLoader.seedCache(bootstrap.queryCache);
  final receivePort = ReceivePort();
  bootstrap.mainSendPort.send(receivePort.sendPort);

  String? openPath;
  SeforimRepository? repository;
  var suspended = false;
  var closed = false;
  final resolvedBooks = <String, db_models.Book?>{};

  bool closeConnection() {
    final closing = repository;
    repository = null;
    openPath = null;
    resolvedBooks.clear();
    try {
      closing?.database.close();
      return true;
    } catch (e) {
      debugPrint('[DbReadWorker] close failed: $e');
      return false;
    }
  }

  Future<SeforimRepository> ensureRepo(String path) async {
    if (suspended || closed) throw const _Suspended();
    final current = repository;
    if (current != null && openPath == path) return current;
    closeConnection();
    final repo = SeforimRepository(
      MyDatabase.withPath(path, readOnly: true, official: true),
    );
    try {
      await repo.ensureInitialized();
      final cacheKib = bootstrap.cacheKib;
      if (cacheKib != null) {
        await repo.executeRawQuery('PRAGMA cache_size=-$cacheKib');
      }
    } catch (_) {
      repo.database.close();
      rethrow;
    }
    repository = repo;
    openPath = path;
    return repo;
  }

  Future<db_models.Book?> resolveOfficialBook(
    SeforimRepository repo,
    String title,
    int? categoryId,
  ) async {
    final key = '$title\u0000${categoryId ?? ''}';
    if (resolvedBooks.containsKey(key)) return resolvedBooks[key];
    final resolved = await BookDatabaseResolver.resolveBookInCandidates(
      title: title,
      candidates: [
        ResolvedBookRepositoryCandidate(
          repository: repo,
          source: BookSource.official,
        ),
      ],
      categoryId: categoryId,
      allowLegacyOfficialTitle: false,
    );
    if (resolvedBooks.length >= _maxResolvedBooks) resolvedBooks.clear();
    return resolvedBooks[key] = resolved?.book;
  }

  // קריאת ספר שלם נמשכת שניות: suspend/close שהגיע קוטע אותה, במקום שיפוג
  // ה-timeout שלו ועדכון הספרייה ייכשל על קובץ תפוס.
  Future<void> yieldToControls() async {
    await Future<void>.delayed(Duration.zero);
    if (suspended || closed) throw const _Suspended();
  }

  Future<void> waitForCheckpoint(SendPort checkpointPort) async {
    final release = ReceivePort();
    try {
      checkpointPort.send(release.sendPort);
      await release.first;
    } finally {
      release.close();
    }
  }

  Future<void> bookReadCheckpoint() async {
    if (bootstrap.bookReadCheckpointPort case final port?) {
      await waitForCheckpoint(port);
    }
    await yieldToControls();
  }

  Future<Object?> dispatch(String method, Map<String, Object?> args) async {
    switch (method) {
      case 'suspend':
        suspended = true;
        return closeConnection();
      case 'resume':
        suspended = false;
        return null;
      case 'close':
        closed = true;
        return closeConnection();
      case 'open':
        closed = false;
        return null;
      case 'lifecycleState':
        closed = args['closed'] as bool;
        suspended = args['suspended'] as bool;
        return args['mustClose'] == true || closed || suspended
            ? closeConnection()
            : true;
      case 'clearBookCache':
        resolvedBooks.clear();
        return null;
      case 'shrinkMemory':
        return repository?.database.shrinkMemoryIfOpen() ?? false;
      case 'cacheSizeForTesting':
        final repo = await ensureRepo(args['dbPath'] as String);
        final db = await repo.database.database;
        return db.select('PRAGMA cache_size').single.values.single;
      case 'linkContent':
        final repo = await ensureRepo(args['dbPath'] as String);
        final book = await resolveOfficialBook(
          repo,
          args['title'] as String,
          args['categoryId'] as int?,
        );
        return _officialLinkContent(repo, book, args);
      case 'bookRead':
        final repo = await ensureRepo(args['dbPath'] as String);
        return _readBooks(repo, args);
      case 'breadcrumb' || 'heRef':
        final repo = await ensureRepo(args['dbPath'] as String);
        return _readLineRef(repo, method, args);
      case 'lineContents' || 'lines' || 'refSectionLines':
        final repo = await ensureRepo(args['dbPath'] as String);
        return _readBookLines(repo, method, args);
      case 'commentatorsByBook':
        final repo = await ensureRepo(args['dbPath'] as String);
        return repo.database.linkDao.selectCommentatorsByBook(
          args['bookId'] as int,
        );
      case 'bookCatalog':
        final repo = await ensureRepo(args['dbPath'] as String);
        return (
          books: await repo.getAllBooksLean(),
          categories: await repo.getAllCategories(),
        );
      case 'siblingCommentaryRows':
        final repo = await ensureRepo(args['dbPath'] as String);
        return _readSiblingCommentaryRows(repo, args);
      case 'bookText':
        final repo = await ensureRepo(args['dbPath'] as String);
        return readBookContentText(
          await repo.database.database,
          _bookTextKey(args),
          checkpoint: bookReadCheckpoint,
        );
      case 'bookTextBytes':
        final repo = await ensureRepo(args['dbPath'] as String);
        return readBookContentTransferable(
          await repo.database.database,
          _bookTextKey(args),
          checkpoint: bookReadCheckpoint,
        );
      default:
        final repo = await ensureRepo(args['dbPath'] as String);
        final connection = (
          db: await repo.database.database,
          capabilities: await repo.database.capabilities,
        );
        return runRangeRequestOnConnection(method, args, connection);
    }
  }

  Future<Map<String, Object?>> runItem(
    String method,
    Map<String, Object?> args,
  ) async {
    try {
      if (method == 'batch') {
        final results = <Map<String, Object?>>[];
        for (final item in (args['items'] as List).cast<Map>()) {
          // השאילתות סינכרוניות: בלי ויתור על תור האירועים suspend/close שהגיע
          // לא ייקלט עד סוף ה-batch.
          if (results.isNotEmpty) await Future<void>.delayed(Duration.zero);
          results.add(
            await runItem(
              item['method'] as String,
              (item['args'] as Map).cast<String, Object?>(),
            ),
          );
        }
        return {'result': results};
      }
      return {'result': await dispatch(method, args)};
    } on _Suspended {
      return const {'suspended': true};
    } catch (e, stackTrace) {
      return {'error': e.toString(), 'stack': '$stackTrace'};
    }
  }

  // עיבוד סדרתי: פקודת סגירה לא תסגור חיבור באמצע שאילתה בנקודת await.
  final controls = <Map>[];
  final queue = <Map>[];
  var draining = false;

  Future<void> drain() async {
    if (draining) return;
    draining = true;
    try {
      while (controls.isNotEmpty || queue.isNotEmpty) {
        // מחזור באירועים: פקודת בקרה שכבר הגיעה נקלטת לפני הבקשה הבאה.
        await Future<void>.delayed(Duration.zero);
        if (controls.isEmpty && queue.isEmpty) break;
        final message = controls.isNotEmpty
            ? controls.removeAt(0)
            : queue.removeAt(0);
        final method = message['method'] as String;
        final reply = await runItem(
          method,
          (message['args'] as Map).cast<String, Object?>(),
        );
        final checkpointPort = bootstrap.lifecycleRecoveryCheckpointPort;
        if (method == 'lifecycleState' && checkpointPort != null) {
          await waitForCheckpoint(checkpointPort);
        }
        bootstrap.mainSendPort.send({'id': message['id'], ...reply});
      }
    } finally {
      draining = false;
    }
  }

  receivePort.listen((dynamic message) {
    if (message is! Map) return;
    final method = message['method'];
    if (const {
      'suspend',
      'resume',
      'close',
      'open',
      'lifecycleState',
      'clearBookCache',
      'shrinkMemory',
    }.contains(method)) {
      final state = method == 'lifecycleState' ? message['args'] as Map : null;
      final suspend = method == 'suspend' || state?['suspended'] == true;
      final close =
          method == 'close' ||
          state?['closed'] == true ||
          state?['mustClose'] == true;
      if (suspend || close) {
        // הדגל נקבע כבר כאן, כדי שגם פריטי batch שרץ כעת לא יתחילו שאילתה חדשה
        // ולא יפתחו מחדש את החיבור לפני שהפקודה עצמה מבוצעת.
        if (suspend) suspended = true;
        if (close) closed = true;
        for (final queued in queue) {
          bootstrap.mainSendPort.send({'id': queued['id'], 'suspended': true});
        }
        queue.clear();
      }
      controls.add(message);
    } else {
      queue.add(message);
    }
    drain();
  });
}
