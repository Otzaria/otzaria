import 'dart:async';
import 'dart:collection';
import 'dart:isolate';

import 'package:flutter/foundation.dart'
    show ValueNotifier, debugPrint, kDebugMode, visibleForTesting;
import 'package:otzaria/core/error_log_file.dart';
import 'package:otzaria/core/messages/library_messages.dart';
import 'package:otzaria/data/data_providers/book_database_resolver.dart';
import 'package:otzaria/data/data_providers/book_text_reader.dart';
import 'package:otzaria/data/data_providers/database_library_provider.dart'
    show runRangeRequestOnConnection;
import 'package:otzaria/data/sqlite/sqlite3_api.dart' as sqlite3;
import 'package:otzaria/migration/database/book_read.dart';
import 'package:otzaria/migration/database/daos/database.dart';
import 'package:otzaria/migration/database/db_capabilities.dart';
import 'package:otzaria/migration/database/query_loader.dart';
import 'package:otzaria/migration/database/repository/seforim_repository.dart';
import 'package:otzaria/migration/models/book.dart' as db_models;
import 'package:otzaria/migration/models/line.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/utils/file/document_format.dart';

part 'db_read_worker_isolate.dart';
part 'db_read_worker_queries.dart';

/// חיבור RO פתוח ויכולותיו, כפי שה-worker מעביר לטעינות הטווח.
typedef ReadOnlyConnection = ({
  sqlite3.Database db,
  DbCapabilities capabilities,
});

/// ה-worker לא ענה, נפל או לא עלה — הקורא עובר למסלול חלופי.
class DbReadWorkerUnavailable implements Exception {
  const DbReadWorkerUnavailable(this.reason);

  final String reason;

  @override
  String toString() => 'DbReadWorkerUnavailable: $reason';
}

/// התור מלא או פג תוקפו; פתיחת חיבור חלופי רק תגדיל את העומס.
class DbReadWorkerBusy implements Exception {
  const DbReadWorkerBusy(this.reason);

  final String reason;

  @override
  String toString() => 'DbReadWorkerBusy: $reason';
}

/// ה-worker מושהה לכתיבה חיצונית; אסור לפתוח את seforim.db עד השחרור.
class DbReadWorkerSuspended implements Exception {
  const DbReadWorkerSuspended();

  @override
  String toString() => 'DbReadWorkerSuspended';
}

/// שחרור seforim.db לא אומת. [message] מוצגת למשתמש כמות שהיא.
class LibraryDbNotReleased extends StateError {
  LibraryDbNotReleased(super.message);

  @override
  String toString() => message;
}

/// נזרק כשרק ה-worker לא שחרר את הקובץ, כדי שעדכון שכבר הצליח יוכל להמשיך.
class DbReadWorkerNotReleased extends LibraryDbNotReleased {
  DbReadWorkerNotReleased(super.message);
}

/// שני חיבורי RO עצלים: טווחים וקישורים באחד, ספרים שלמים בשני.
/// קריאת ספר אינה מעכבת פתיחה וגלילה של ספר אחר.
class DbReadWorker {
  DbReadWorker._(this._slot);

  static final _ranges = _WorkerSlot('db_read_worker');
  static final _books = _WorkerSlot('book_text_worker');
  static final _slots = [_ranges, _books];
  final _WorkerSlot _slot;
  static int _generation = 0;
  static bool _suspendedForExternalWrite = false;
  static bool _closedUntilReopen = false;

  /// המסד משוחרר לכתיבה חיצונית או סגור; קריאה חדשה תיכשל.
  static bool get isReleased =>
      _suspendedForExternalWrite || _closedUntilReopen;
  static final Set<Future<void>> _oneShotReads = {};
  static Completer<bool>? _oneShotWaiter;
  static Timer? _oneShotWaitTimer;

  /// חיבורים זמניים שרצים יחד (fallback, קטלוג ודורות); השאר בתור. שתיים
  /// ולא אחת: קריאת ספר שלם איטית לא תחסום לבדה טווח קטן.
  @visibleForTesting
  static int maxFallbackReads = 2;
  static int _activeFallbackReads = 0;
  static final Queue<_FallbackWaiter> _fallbackQueue = Queue();
  static int _fallbackQueuedBytes = 0;

  @visibleForTesting
  static int maxQueuedFallbackReads = 32;

  @visibleForTesting
  static int maxPendingWorkerReads = 64;

  /// אומדן זיכרון תיאורי הבקשות בלבד, ללא תוצאות או מטמון SQLite.
  @visibleForTesting
  static int maxPendingRequestBytes = 512 * 1024;

  @visibleForTesting
  static Duration admissionTimeout = const Duration(seconds: 10);

  static const _maxBatchItems = 64;
  static const _maxPendingLifecycleCommands = 4;

  /// בקשה שלא נענתה בזמן הזה מסמנת את ה-worker כתקוע; עד שיענה, הבקשות
  /// עוברות למסלול חלופי מחוץ ל-UI isolate.
  @visibleForTesting
  static Duration stallTimeout = const Duration(seconds: 10);

  // קצר בכוונה: פקודת בקרה ממתינה רק לבקשה שכבר בביצוע, וכל המתנה
  // מעכבת את עדכון הספרייה ואת הסגירה.
  @visibleForTesting
  static Duration lifecycleCommandTimeout = const Duration(seconds: 4);

  /// שער בדיקה בנקודת checkpoint של ספר שלם; מקבל SendPort לשחרור הקריאה.
  @visibleForTesting
  static SendPort? bookReadCheckpointPort;

  /// שער בדיקה לפני העברת תשובת ההתאוששות ל-isolate הקורא.
  @visibleForTesting
  static SendPort? lifecycleRecoveryCheckpointPort;

  /// רץ ראשון בכל isolate של ה-worker; בדיקות טוענות בו את libzstd.
  @visibleForTesting
  static void Function()? workerSetUpForTesting;

  static Iterable<DbReadWorker> get _runningWorkers => _slots
      .map((slot) => slot.instance)
      .whereType<DbReadWorker>()
      .where((worker) => !worker._disposed);

  /// כולל קריאות שעדיין חיות אחרי timeout, בלי ליצור worker חדש.
  static bool get hasPendingReads =>
      _oneShotReads.isNotEmpty ||
      _fallbackQueue.isNotEmpty ||
      _batch.isNotEmpty ||
      _slots.any((slot) => slot.spawnFuture != null) ||
      _runningWorkers.any(
        (worker) =>
            worker._pending.isNotEmpty ||
            worker._deferredLifecycle != null ||
            worker._lifecycleRecovery != null,
      );

  static Future<DbReadWorker> _instanceOrSpawn(_WorkerSlot slot) {
    final existing = slot.instance;
    if (existing != null && !existing._disposed) return Future.value(existing);
    final pending = slot.spawnFuture;
    if (pending != null) return pending;
    late final Future<DbReadWorker> spawning;
    spawning = _spawn(slot).then(
      (service) {
        if (!identical(slot.spawnFuture, spawning)) {
          service._tearDown();
          throw const DbReadWorkerUnavailable('spawn superseded');
        }
        slot.instance = service;
        slot.spawnFuture = null;
        // נשלח לפני כל בקשה שממתינה ל-spawn, כדי שלא ייפתח חיבור בחלון הכתיבה.
        if (_suspendedForExternalWrite) {
          service._send('suspend', const {}).ignore();
        }
        if (_closedUntilReopen) {
          service._send('close', const {}).ignore();
        }
        return service;
      },
      onError: (Object error, StackTrace st) {
        if (identical(slot.spawnFuture, spawning)) slot.spawnFuture = null;
        throw DbReadWorkerUnavailable('spawn failed: $error');
      },
    );
    return slot.spawnFuture = spawning;
  }

  static Future<DbReadWorker> _spawn(_WorkerSlot slot) async {
    await QueryLoader.initialize();
    final service = DbReadWorker._(slot);
    service._messagesSub = service._receivePort.listen(service._handleMessage);
    service._errorSub = service._errorPort.listen(service._handleWorkerError);
    service._exitSub = service._exitPort.listen(service._handleWorkerExit);
    try {
      service._isolate = await Isolate.spawn<_Bootstrap>(
        _workerMain,
        _Bootstrap(
          mainSendPort: service._receivePort.sendPort,
          queryCache: QueryLoader.cacheSnapshot,
          bookReadCheckpointPort: identical(slot, _books)
              ? bookReadCheckpointPort
              : null,
          lifecycleRecoveryCheckpointPort: lifecycleRecoveryCheckpointPort,
          setUpForTesting: workerSetUpForTesting,
          cacheKib: identical(slot, _books) ? 8000 : null,
        ),
        debugName: slot.name,
        onError: service._errorPort.sendPort,
        onExit: service._exitPort.sendPort,
      );
      await service._readyCompleter.future;
    } catch (_) {
      service._tearDown();
      rethrow;
    }
    return service;
  }

  final ReceivePort _receivePort = ReceivePort();
  final ReceivePort _errorPort = ReceivePort();
  final ReceivePort _exitPort = ReceivePort();
  late final StreamSubscription<dynamic> _messagesSub;
  late final StreamSubscription<dynamic> _errorSub;
  late final StreamSubscription<dynamic> _exitSub;
  final Completer<void> _readyCompleter = Completer<void>();
  final Map<int, Completer<Object?>> _pending = {};
  final Map<String, Future<Object?>> _maintenanceRequests = {};
  // חזרה אחרי timeout אינה מצמידה listener נוסף לפקודה שעדיין חיה.
  final _lifecycleWaits = Expando<Future<Object?>>();
  int _pendingLifecycleCommands = 0;
  _DeferredLifecycle? _deferredLifecycle;
  Future<Object?>? _lifecycleRecovery;
  Isolate? _isolate;
  SendPort? _commandPort;
  int _nextId = 0;
  bool _disposed = false;
  bool get _stalled => _slot.stalled;
  set _stalled(bool value) => _slot.stalled = value;

  /// שולח בקשה ל-worker. [DbReadWorkerUnavailable] מציין worker שאינו זמין,
  /// [DbReadWorkerBusy] מציין עומס שאין לעקוף ב-fallback, ו-[DbReadWorkerSuspended]
  /// מציין כתיבה חיצונית.
  static Future<Object?> request(
    String method,
    Map<String, Object?> args,
  ) async {
    final generation = _generation;
    // קודם ההשהיה: worker תקוע היה שולח את הקורא לפתוח את הקובץ באמצע כתיבה.
    if (_suspendedForExternalWrite || _closedUntilReopen) {
      throw const DbReadWorkerSuspended();
    }
    final slot = method == 'bookText' || method == 'bookTextBytes'
        ? _books
        : _ranges;
    if (slot.stalled) throw const DbReadWorkerUnavailable('stalled');
    final bytes = _requestBytes(args);
    if (slot.reads.length >= maxPendingWorkerReads ||
        slot.pendingBytes + bytes > maxPendingRequestBytes) {
      throw const DbReadWorkerBusy('worker queue capacity');
    }
    final reservation = _ReadReservation(bytes);
    slot.reads.add(reservation);
    slot.pendingBytes += bytes;
    final run = _requestOnSlot(slot, method, args, generation).whenComplete(() {
      slot.reads.remove(reservation);
      slot.pendingBytes -= bytes;
      if (slot.reads.isEmpty && slot.instance == null) slot.stalled = false;
    });
    try {
      final result = await run.timeout(
        stallTimeout,
        onTimeout: () {
          if (generation != _generation) {
            throw const DbReadWorkerSuspended();
          }
          slot.stalled = true;
          debugPrint('[DbReadWorker] "$method" stalled — using fallback');
          _logStall(method, args, slot.name);
          throw const DbReadWorkerUnavailable('timeout');
        },
      );
      if (generation != _generation) throw const DbReadWorkerSuspended();
      return result;
    } on _WorkerReadError catch (error) {
      if (generation != _generation) throw const DbReadWorkerSuspended();
      _logReadFailure(method, args, slot.name, error);
      rethrow;
    } catch (_) {
      if (generation != _generation) throw const DbReadWorkerSuspended();
      rethrow;
    }
  }

  static Future<Object?> _requestOnSlot(
    _WorkerSlot slot,
    String method,
    Map<String, Object?> args,
    int generation,
  ) async {
    final service = await _instanceOrSpawn(slot);
    while (true) {
      if (_suspendedForExternalWrite ||
          _closedUntilReopen ||
          generation != _generation) {
        throw const DbReadWorkerSuspended();
      }
      final recovery =
          service._deferredLifecycle?.completer.future ??
          service._lifecycleRecovery;
      if (recovery == null) return service._send(method, args);
      await recovery;
    }
  }

  static final Set<String> _loggedFailures = {};

  /// סוגי כשל שנרשמו ב-errors.txt בתהליך הזה; תקרה, כי כשל חוזר בכל לחיצה.
  static const _maxLoggedFailures = 20;

  /// בבדיקות ובהרצת פיתוח לא נרשם, כדי לא לכתוב ל-errors.txt של המפתח.
  @visibleForTesting
  static bool logFailuresInDebug = false;

  @visibleForTesting
  static void resetLoggedFailuresForTesting() => _loggedFailures.clear();

  /// נדלק כשקריאה נכשלה כי seforim.db עצמו פגום, ונכבה רק אחרי
  /// התקנת מסד חדש בהצלחה; קריאה פגומה אחריה מדליקה אותו שוב.
  static final ValueNotifier<bool> corruptDatabaseDetected = ValueNotifier(
    false,
  );

  /// הקוראים מציגים הודעה כללית או רשימה ריקה, ולכן השגיאה עצמה נרשמת כאן.
  static void _logReadFailure(
    String method,
    Map<String, Object?> args,
    String connection,
    _WorkerReadError error,
  ) {
    if (_isCorruptDatabaseError(error.message)) {
      corruptDatabaseDetected.value = true;
    }
    if (kDebugMode && !logFailuresInDebug) return;
    final kind = '$method|${error.message.split('\n').first}';
    if (_loggedFailures.length >= _maxLoggedFailures ||
        !_loggedFailures.add(kind)) {
      return;
    }
    try {
      ErrorLogFile.appendInBackground(
        title: 'DB read worker failure',
        error: error.message,
        stackTrace: error.stack,
        details: {
          'Method': method,
          'Connection': connection,
          'Database': args['dbPath']?.toString(),
          'Args': _describeArgs(args),
        },
      );
    } catch (_) {
      // כשל בכתיבת הלוג אינו משנה את תשובת הקריאה.
    }
  }

  static String _describeArgs(Map<String, Object?> args) => [
    for (final MapEntry(:key, :value) in args.entries)
      if (key != 'dbPath' && (value is num || value is String)) '$key=$value',
  ].join(', ');

  // חלק מהמסלולים החלופיים רצים על ה-UI isolate; בלי הרשומה תקיעה שנגרמה
  // מהם אינה מזוהה בדוח.
  static void _logStall(
    String method,
    Map<String, Object?> args,
    String connection,
  ) {
    if (kDebugMode && !logFailuresInDebug) return;
    if (_loggedFailures.length >= _maxLoggedFailures ||
        !_loggedFailures.add('$method|stalled')) {
      return;
    }
    ErrorLogFile.appendInBackground(
      title: 'DB read worker stalled',
      error:
          '"$method" did not answer within ${stallTimeout.inSeconds}s; '
          'using fallback',
      details: {
        'Method': method,
        'Connection': connection,
        'Args': _describeArgs(args),
      },
    );
  }

  /// אצוות התאוששות על חיבור זמני מחוץ ל-UI isolate.
  static Future<List<Map<String, Object?>>> _batchOnFreshIsolate(
    List<Map<String, Object?>> items,
  ) async {
    if (_suspendedForExternalWrite || _closedUntilReopen) {
      throw const DbReadWorkerSuspended();
    }
    final generation = _generation;
    return trackFallbackRead(
      () async {
        await QueryLoader.initialize();
        if (generation != _generation) throw const DbReadWorkerSuspended();
        final queryCache = QueryLoader.cacheSnapshot;
        return Isolate.run(
          () => _readBatchOnFreshConnection(items, queryCache),
        );
      },
      requestArguments: {'items': items},
    );
  }

  /// קריאה על חיבור זמני כפופה לאותו admission גם בקטלוג ובדורות הספרים.
  /// השהיה לכתיבה חיצונית ממתינה לה עד שתשחרר את הקובץ.
  static Future<T> runOnFreshIsolate<T>(
    FutureOr<T> Function() read, {
    Map<String, Object?>? requestArguments,
  }) => trackFallbackRead(
    () => Isolate.run(read),
    requestArguments: requestArguments,
  );

  /// קריאת מטא־דאטה שכבר חולקת Future אחד בין קוראים, גם כשה־fallback עמוס.
  /// החלפת המסד ממתינה לסגירת החיבור שלה.
  static Future<T> runMetadataOnFreshIsolate<T>(T Function() read) =>
      _trackTemporaryRead(() => Isolate.run(read));

  /// מסלול ההתאוששות משתמש באותה מכסת חיבורים זמניים.
  static Future<T> runFallbackOnFreshIsolate<T>(
    FutureOr<T> Function() read, {
    Map<String, Object?>? requestArguments,
  }) => runOnFreshIsolate(read, requestArguments: requestArguments);

  /// רישום קריאה זמנית כפוף לאותו admission, לפני הפעלת הקורא.
  static Future<T> trackTemporaryRead<T>(Future<T> Function() read) =>
      trackFallbackRead(read);

  /// הגבלת קריאות חיות: timeout אינו עוצר I/O ולכן אינו מפנה מקום.
  /// ההמתנה בתור מוגבלת בנפח, בכמות וב-[admissionTimeout].
  static Future<T> trackFallbackRead<T>(
    Future<T> Function() read, {
    Map<String, Object?>? requestArguments,
  }) async {
    if (_suspendedForExternalWrite || _closedUntilReopen) {
      throw const DbReadWorkerSuspended();
    }
    final generation = _generation;
    final bytes = _requestBytes(requestArguments);
    if (bytes > maxPendingRequestBytes) {
      throw const DbReadWorkerBusy('fallback request size');
    }
    if (_activeFallbackReads < maxFallbackReads) {
      _activeFallbackReads++;
    } else {
      if (_fallbackQueue.length >= maxQueuedFallbackReads ||
          _fallbackQueuedBytes + bytes > maxPendingRequestBytes) {
        throw const DbReadWorkerBusy('fallback queue capacity');
      }
      final turn = _FallbackWaiter(bytes);
      _fallbackQueue.add(turn);
      _fallbackQueuedBytes += bytes;
      final deadline = Timer(admissionTimeout, () {
        if (!_fallbackQueue.remove(turn)) return;
        _fallbackQueuedBytes -= bytes;
        turn.completer.completeError(
          const DbReadWorkerBusy('fallback admission timeout'),
        );
      });
      try {
        await turn.completer.future;
      } finally {
        deadline.cancel();
      }
    }
    try {
      if (generation != _generation) throw const DbReadWorkerSuspended();
      return await _trackTemporaryRead(read);
    } finally {
      if (_fallbackQueue.isEmpty) {
        _activeFallbackReads--;
      } else {
        final next = _fallbackQueue.removeFirst();
        _fallbackQueuedBytes -= next.bytes;
        next.completer.complete();
      }
    }
  }

  // ממתין בתור עוד לא תפס מקום, ולכן אינו משחרר אחד.
  static void _failQueuedReads() {
    while (_fallbackQueue.isNotEmpty) {
      _fallbackQueue.removeFirst().completer.completeError(
        const DbReadWorkerSuspended(),
      );
    }
    _fallbackQueuedBytes = 0;
    for (final item in _batch) {
      item.completer.completeError(const DbReadWorkerSuspended());
    }
    _batch.clear();
    _batchBytes = 0;
  }

  /// עוקב אחר קריאה זמנית במסד הרשמי עד שהחיבור שלה נסגר.
  /// גם fallback שכבר יוצר isolate חייב להשתחרר לפני כתיבה חיצונית.
  static Future<T> _trackTemporaryRead<T>(Future<T> Function() read) async {
    if (_suspendedForExternalWrite || _closedUntilReopen) {
      throw const DbReadWorkerSuspended();
    }
    final generation = _generation;
    final run = read();
    final tracked = run.then<void>((_) {}, onError: (Object _) {});
    _oneShotReads.add(tracked);
    try {
      final result = await run;
      if (generation != _generation) throw const DbReadWorkerSuspended();
      return result;
    } finally {
      _oneShotReads.remove(tracked);
      if (_oneShotReads.isEmpty) _finishOneShotWait(true);
    }
  }

  static Future<bool> _waitForOneShotReads() {
    if (_oneShotReads.isEmpty) return Future.value(true);
    // timeout אינו מצמיד ממתין חדש לקריאות החיות; ניסיון נוסף מקבל חלון חדש.
    final existing = _oneShotWaiter;
    if (existing != null) return existing.future;
    final waiter = _oneShotWaiter = Completer<bool>();
    _oneShotWaitTimer = Timer(lifecycleCommandTimeout, () {
      if (!identical(_oneShotWaiter, waiter)) return;
      debugPrint('[DbReadWorker] fallback reads did not release DB in time');
      _finishOneShotWait(false);
    });
    return waiter.future;
  }

  static void _finishOneShotWait(bool released) {
    _oneShotWaitTimer?.cancel();
    _oneShotWaitTimer = null;
    final waiter = _oneShotWaiter;
    _oneShotWaiter = null;
    waiter?.complete(released);
  }

  static final List<_BatchItem> _batch = [];
  static int _batchBytes = 0;

  /// כמו [request], אבל בקשות שנשלחות באותו סבב סינכרוני (למשל כל המפרשים
  /// שנבנו באותו פריים) יוצאות ל-worker כבקשה אחת.
  static Future<Object?> batched(String method, Map<String, Object?> args) {
    if (_suspendedForExternalWrite || _closedUntilReopen) {
      return Future.error(const DbReadWorkerSuspended());
    }
    final bytes = _requestBytes({'method': method, 'args': args});
    if (bytes > maxPendingRequestBytes) {
      return Future.error(const DbReadWorkerBusy('batch item size'));
    }
    if (_batch.isNotEmpty &&
        (_batch.length >= _maxBatchItems ||
            _batchBytes + bytes > maxPendingRequestBytes ~/ 2)) {
      unawaited(_flushBatch());
    }
    final item = _BatchItem(method, args);
    _batch.add(item);
    _batchBytes += bytes;
    if (_batch.length == 1) scheduleMicrotask(_flushBatch);
    return item.completer.future;
  }

  /// קריאת ספרים מלאה, כולל בדיקות הסכמה והיחסים, מחוץ ל-UI isolate.
  static Future<Object?> readBooks(
    String dbPath,
    BookReadOperation operation,
    List<Object?> arguments, {
    required bool includeRelations,
  }) => batched('bookRead', {
    'dbPath': dbPath,
    'operation': operation,
    'arguments': arguments,
    'includeRelations': includeRelations,
  });

  /// תוכן כל שורות [bookId] ב-seforim.db שב-[dbPath], בסדר השורות.
  static Future<List<String>> lineContents(String dbPath, int bookId) async =>
      (await batched('lineContents', {
        'dbPath': dbPath,
        'bookId': bookId,
      }) as List).cast<String>();

  /// השורות [startIndex]..[endIndex] (כולל, 0-based) של [bookId].
  static Future<List<BookLineText>> lines(
    String dbPath,
    int bookId,
    int startIndex,
    int endIndex,
  ) async => (await batched('lines', {
    'dbPath': dbPath,
    'bookId': bookId,
    'startIndex': startIndex,
    'endIndex': endIndex,
  }) as List).cast<BookLineText>();

  /// שורות רצופות עד סוף קידומת ה-heRef של [firstLine].
  static Future<List<Line>> refSectionLines(
    String dbPath,
    int bookId,
    int firstLine,
  ) async => (await batched('refSectionLines', {
    'dbPath': dbPath,
    'bookId': bookId,
    'firstLine': firstLine,
  }) as List).cast<Line>();

  static Future<void> _flushBatch() async {
    if (_batch.isEmpty) return;
    final generation = _generation;
    final items = List.of(_batch);
    _batch.clear();
    _batchBytes = 0;
    try {
      final requests = [
        for (final item in items) {'method': item.method, 'args': item.args},
      ];
      List results;
      try {
        results = await request('batch', {'items': requests}) as List;
        if (generation != _generation) throw const DbReadWorkerSuspended();
        if (results.any(
          (result) => result is Map && result.containsKey('error'),
        )) {
          results = await _batchOnFreshIsolate(requests);
        }
      } on DbReadWorkerUnavailable {
        if (generation != _generation) throw const DbReadWorkerSuspended();
        results = await _batchOnFreshIsolate(requests);
      }
      if (generation != _generation) throw const DbReadWorkerSuspended();
      for (var i = 0; i < items.length; i++) {
        final result = results[i] as Map;
        final completer = items[i].completer;
        if (result['suspended'] == true) {
          completer.completeError(const DbReadWorkerSuspended());
        } else if (result.containsKey('error')) {
          final error = _WorkerReadError.from(result);
          _logReadFailure(
            items[i].method,
            items[i].args,
            'one-shot isolate',
            error,
          );
          completer.completeError(error);
        } else {
          completer.complete(result['result']);
        }
      }
    } catch (error) {
      for (final item in items) {
        if (!item.completer.isCompleted) item.completer.completeError(error);
      }
    }
  }

  /// משחרר את חיבור ה-RO לפני כתיבה חיצונית ומונע פתיחה עד
  /// [resumeAfterExternalWrite]. `false` — השחרור לא אומת.
  static Future<bool> suspendForExternalWrite() async {
    _suspendedForExternalWrite = true;
    _generation++;
    _failQueuedReads();
    final released = await Future.wait([
      for (final service in _runningWorkers)
        service
            ._lifecycle('suspend', const {})
            .then(
              (value) => value == true,
              onError: (Object error) {
                if (error is DbReadWorkerBusy) return false;
                throw error;
              },
            ),
      _waitForOneShotReads(),
    ]);
    return released.every((value) => value);
  }

  static Future<void> resumeAfterExternalWrite() async {
    _suspendedForExternalWrite = false;
    await Future.wait([
      for (final service in _runningWorkers)
        service._lifecycle('resume', const {}),
    ]);
  }

  /// סוגר את החיבור עד [allowReopen]. נקרא כשהחיבור הראשי נסגר,
  /// כדי שה-worker לא יחזיק את הקובץ אחרי שה-provider שחרר אותו.
  /// [wait] דורש אישור מכל worker ומכל קריאה זמנית. ביציאה הוא כבוי.
  static Future<void> closeConnectionIfRunning({bool wait = true}) async {
    _closedUntilReopen = true;
    _generation++;
    _failQueuedReads();
    final closings = <Future<Object?>>[];
    for (final service in _runningWorkers) {
      final rejected = service._lifecycleQueueFull;
      final closing = service._send('close', const {});
      if (wait && rejected) {
        closings.add(closing);
      } else if (!wait) {
        closing.ignore();
      } else {
        closings.add(service._awaitLifecycle(closing, 'close'));
      }
    }
    if (wait) {
      final released = await Future.wait<Object?>([
        ...closings,
        _waitForOneShotReads(),
      ]);
      if (released.any((value) => value != true)) {
        throw DbReadWorkerNotReleased(LibraryMessages.libraryDbBusy);
      }
    }
  }

  /// שוכח את הספרים שנפתרו — נקרא מיד אחרי commit של עדכון, כדי שבקשה
  /// שלפני הסגירה לא תקבל מזהה ספר ישן.
  /// מתיר שוב פתיחת חיבור אחרי [closeConnectionIfRunning]; נקרא רק אחרי אתחול
  /// מוצלח של ה-provider, כדי שקורא מקביל לא יפתח קובץ שמוחלף.
  static void allowReopen() {
    _closedUntilReopen = false;
    for (final service in _runningWorkers) {
      service._send('open', const {}).ignore();
    }
  }

  /// משחרר את מטמון הדפים של חיבורי ה-workers; לא מפעיל worker ולא פותח חיבור.
  static Future<bool> shrinkMemoryIfRunning() async {
    final results = await Future.wait([
      for (final service in _runningWorkers)
        if (!service._stalled && service._pending.isEmpty)
          service._lifecycle('shrinkMemory', const {}),
    ]);
    return results.any((result) => result == true);
  }

  static void clearBookCacheIfRunning() {
    for (final service in _runningWorkers) {
      service._send('clearBookCache', const {}).ignore();
    }
  }

  @visibleForTesting
  static Future<Object?> cacheSizeForTesting(
    String dbPath, {
    required bool books,
  }) async {
    final service = await _instanceOrSpawn(books ? _books : _ranges);
    return service._send('cacheSizeForTesting', {'dbPath': dbPath});
  }

  @visibleForTesting
  static void disposeForTesting() {
    _closedUntilReopen = false;
    bookReadCheckpointPort = null;
    lifecycleRecoveryCheckpointPort = null;
    _generation++;
    _failQueuedReads();
    for (final slot in _slots) {
      slot.spawnFuture = null;
      slot.instance?._tearDown();
    }
  }

  /// תמונת עומס ללא פתיחת חיבור. liveWorkers כולל workers מוכנים גם כשהם
  /// בטלים; activeWorkerReads סופר slots עם reservation, כולל spawn ממתין.
  /// אלו אינם OS threads. queuedReads סופר הודעות worker, callbacks חלופיים
  /// ופריטים שטרם אוגדו. הבייטים הם אומדן תיאורי הבקשות שבתור, ללא תוצאות.
  static ({
    int liveWorkers,
    int activeWorkerReads,
    int activeFallbackReads,
    int pendingWorkerReads,
    int queuedReads,
    int estimatedQueuedBytes,
  })
  get resourceUsage => (
    liveWorkers: _runningWorkers.length,
    activeWorkerReads: _slots.where((slot) => slot.reads.isNotEmpty).length,
    activeFallbackReads: _activeFallbackReads,
    pendingWorkerReads: _slots.fold(
      0,
      (count, slot) => count + slot.reads.length,
    ),
    queuedReads:
        _batch.length +
        _fallbackQueue.length +
        _slots.fold(0, (count, slot) => count + slot.reads.skip(1).length),
    estimatedQueuedBytes:
        _batchBytes +
        _fallbackQueuedBytes +
        _slots.fold(
          0,
          (bytes, slot) =>
              bytes + slot.reads.skip(1).fold(0, (n, r) => n + r.bytes),
        ),
  );

  Future<Object?> _lifecycle(String method, Map<String, Object?> args) =>
      _awaitLifecycle(_send(method, args), method);

  Future<Object?> _awaitLifecycle(Future<Object?> request, String method) =>
      _lifecycleWaits[request] ??= _waitForLifecycle(request, method);

  Future<Object?> _waitForLifecycle(
    Future<Object?> request,
    String method,
  ) async {
    try {
      return await request.timeout(lifecycleCommandTimeout);
    } on TimeoutException {
      request.ignore();
      debugPrint('[DbReadWorker] $method timed out — DB handle may be open');
    } on DbReadWorkerBusy {
      rethrow;
    } catch (e) {
      debugPrint('[DbReadWorker] $method failed: $e');
    }
    return null;
  }

  /// מספר ההודעות שנשלחו ל-worker — לבדיקת איגוד הבקשות.
  @visibleForTesting
  static int sentMessageCount = 0;

  Future<Object?> _send(String method, Map<String, Object?> args) {
    if (_disposed) {
      return Future.error(const DbReadWorkerUnavailable('disposed'));
    }
    if (const {'close', 'open', 'suspend', 'resume'}.contains(method)) {
      return _sendLifecycle(method, args);
    }
    if (method != 'shrinkMemory' && method != 'clearBookCache') {
      return _sendRequest(method, args);
    }
    final existing = _maintenanceRequests[method];
    if (existing != null) return existing;
    late final Future<Object?> run;
    run = _sendRequest(method, args).whenComplete(() {
      if (identical(_maintenanceRequests[method], run)) {
        _maintenanceRequests.remove(method);
      }
    });
    return _maintenanceRequests[method] = run;
  }

  bool get _lifecycleQueueFull =>
      _pendingLifecycleCommands >= _maxPendingLifecycleCommands ||
      _deferredLifecycle != null ||
      _lifecycleRecovery != null;

  Future<Object?> _sendLifecycle(String method, Map<String, Object?> args) {
    if (!_lifecycleQueueFull) return _sendLifecycleRequest(method, args);
    final deferred = _deferredLifecycle ??= _DeferredLifecycle();
    deferred.closed = _closedUntilReopen;
    deferred.suspended = _suspendedForExternalWrite;
    final mustClose = method == 'close' || method == 'suspend';
    deferred.mustClose |= mustClose;
    // מצב היעד יוחל אחרי התור, אבל אין אישור סגירה לפקודה שלא התקבלה.
    if (mustClose) {
      return Future.error(const DbReadWorkerBusy('lifecycle queue capacity'));
    }
    return deferred.completer.future;
  }

  Future<Object?> _sendLifecycleRequest(
    String method,
    Map<String, Object?> args,
  ) {
    _pendingLifecycleCommands++;
    return _sendRequest(method, args).whenComplete(() {
      _pendingLifecycleCommands--;
      _flushDeferredLifecycle();
    });
  }

  void _flushDeferredLifecycle() {
    if (_disposed ||
        _pendingLifecycleCommands != 0 ||
        _lifecycleRecovery != null) {
      return;
    }
    final deferred = _deferredLifecycle;
    if (deferred == null) return;
    _deferredLifecycle = null;
    final recovery = deferred.completer.future;
    _lifecycleRecovery = recovery;
    unawaited(
      _sendLifecycleRequest('lifecycleState', {
            'closed': deferred.closed,
            'suspended': deferred.suspended,
            'mustClose': deferred.mustClose,
          })
          .then(
            (result) {
              if (result == true) {
                deferred.completer.complete(result);
              } else {
                deferred.completer.completeError(
                  const DbReadWorkerUnavailable('lifecycle recovery failed'),
                );
              }
            },
            onError: (Object error, StackTrace stack) {
              deferred.completer.completeError(error, stack);
            },
          )
          .whenComplete(() {
            if (identical(_lifecycleRecovery, recovery)) {
              _lifecycleRecovery = null;
            }
            _flushDeferredLifecycle();
          }),
    );
  }

  Future<Object?> _sendRequest(String method, Map<String, Object?> args) async {
    if (_disposed) throw const DbReadWorkerUnavailable('disposed');
    if (!_readyCompleter.isCompleted) await _readyCompleter.future;
    sentMessageCount++;
    final id = _nextId++;
    final completer = Completer<Object?>();
    _pending[id] = completer;
    _commandPort!.send({'id': id, 'method': method, 'args': args});
    return completer.future;
  }

  void _handleMessage(dynamic message) {
    if (message is SendPort) {
      _commandPort = message;
      if (!_readyCompleter.isCompleted) _readyCompleter.complete();
      return;
    }
    if (message is! Map) return;
    _stalled = false;
    final completer = _pending.remove(message['id']);
    if (completer == null || completer.isCompleted) return;
    if (message['suspended'] == true) {
      completer.completeError(const DbReadWorkerSuspended());
    } else if (message.containsKey('error')) {
      completer.completeError(_WorkerReadError.from(message));
    } else {
      completer.complete(message['result']);
    }
  }

  void _handleWorkerError(dynamic message) {
    _failAllPending(DbReadWorkerUnavailable('worker error: $message'));
    _tearDown();
  }

  void _handleWorkerExit(dynamic _) {
    if (_disposed) return;
    _failAllPending(const DbReadWorkerUnavailable('worker exited'));
    _tearDown();
  }

  void _failAllPending(Object error) {
    if (!_readyCompleter.isCompleted) {
      _readyCompleter.future.ignore();
      _readyCompleter.completeError(error);
    }
    final pending = List.of(_pending.values);
    _pending.clear();
    for (final c in pending) {
      if (!c.isCompleted) c.completeError(error);
    }
  }

  void _tearDown() {
    if (_disposed) return;
    _disposed = true;
    _failAllPending(const DbReadWorkerUnavailable('disposed'));
    _deferredLifecycle?.completer.completeError(
      const DbReadWorkerUnavailable('disposed'),
    );
    _deferredLifecycle = null;
    _messagesSub.cancel();
    _errorSub.cancel();
    _exitSub.cancel();
    _receivePort.close();
    _errorPort.close();
    _exitPort.close();
    // ניתוק ה-finalizer של SQLite חייב להסתיים לפני עצירת ה-isolate.
    _isolate?.kill(priority: Isolate.beforeNextEvent);
    if (identical(_slot.instance, this)) _slot.instance = null;
  }
}
