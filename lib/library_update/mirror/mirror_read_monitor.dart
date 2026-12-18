import 'dart:async';
import 'dart:io';

import 'package:collection/collection.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:otzaria/core/local_source_client.dart';

import 'library_mirror.dart';

/// המקור היחיד לאמת על קריאות הכונן: מה בתהליך, הכשל הראשון (גם כשהמוריד
/// בולע אותו), וביטול שעוצר כל קריאה פתוחה.
class MirrorReadMonitor {
  MirrorReadMonitor({
    this.cancelPollInterval = const Duration(milliseconds: 100),
  });

  final Duration cancelPollInterval;

  // לפי זהות הבקשה ([_requestKey]); הכשל והמספור בזמן שנרשם.
  final _failures = <String, (Object, int)>{};
  int _started = 0;
  // כונן שנתקע לא יתאושש באותו פריט: הקריאות הבאות נכשלות מיד.
  TimeoutException? _stalled;
  final _active = <_DriveRead>{};
  Completer<void>? _idle;
  final _pendingSends = <Future<void>>{};
  bool Function()? _isCancelled;
  Timer? _cancelPoll;

  /// מספר הקריאות שעוד קוראות מהכונן.
  @visibleForTesting
  int get activeReads => _active.length;

  /// [isCancelled] נבדק בזמן שיש קריאות פתוחות; כשהוא `true` כולן נקטעות.
  void watchCancellation(bool Function()? isCancelled) {
    _isCancelled = isCancelled;
    _syncCancelPoll();
  }

  /// הקריאות מבחינת הקוראים הסתיימו או בוטלו. לשחרור הכונן,
  /// [pendingSourceReads] ממתין גם לפעולות מערכת קבצים שלא ניתנות לביטול.
  Future<void> settled() {
    if (_active.isEmpty) return Future.value();
    return (_idle ??= Completer<void>()).future;
  }

  /// מסתיים כשהקריאות הפתוחות נסגרות, כולל פעולות שממשיכות אחרי ביטול.
  Future<void>? pendingSourceReads() {
    if (_active.isEmpty && _pendingSends.isEmpty) return null;
    return Future.wait<void>([settled(), ..._pendingSends]);
  }

  /// רושם קריאה שאינה HTTP (קובץ ישיר מהכונן): [pendingSourceReads] ממתין
  /// לסיומה האמיתי, גם כשהקורא ויתר עליה.
  Future<T> track<T>(Future<T> Function() read) {
    final done = Completer<void>();
    _pendingSends.add(done.future);
    return Future<T>.sync(read).whenComplete(() {
      _pendingSends.remove(done.future);
      done.complete();
    });
  }

  /// קוטע כל קריאה פתוחה ב-[http.RequestAbortedException], שאינו כשל כונן.
  void abortAll() {
    for (final read in _active.toList()) {
      read.abort();
    }
  }

  void clear() {
    _failures.clear();
    _stalled = null;
  }

  /// הכשל הראשון שעוד לא נוקה, או `null`.
  Object? take() {
    final failure = _failures.values.firstOrNull?.$1;
    clear();
    return failure;
  }

  void note(Object error, [http.BaseRequest? request]) {
    if (!isDriveFailure(error)) return;
    if (error is TimeoutException) _stalled ??= error;
    _failures.putIfAbsent(_requestKey(request), () => (error, _started));
  }

  /// בקשה חוזרת לאותו טווח, שהחלה אחרי הכשל והסתיימה במלואה, מבטלת את הכשל
  /// שלו. הצלחה של טווח אחר אינה מוכיחה דבר על הטווח שנכשל.
  void _completed(http.BaseRequest request, int ticket) {
    final key = _requestKey(request);
    final failure = _failures[key];
    if (failure != null && ticket > failure.$2) _failures.remove(key);
  }

  /// הכתובת וסוף הטווח: המשך הורדה מבקש את אותו טווח מנקודת ההתקדמות.
  static String _requestKey(http.BaseRequest? request) {
    if (request == null) return '';
    final range = RegExp(
      r'^bytes=\d*-(\d*)$',
    ).firstMatch(request.headers['range']?.trim() ?? '');
    return '${request.url} ${range?.group(1) ?? ''}';
  }

  bool get _cancelled => _isCancelled?.call() ?? false;

  _DriveRead _begin(http.BaseRequest request, Duration timeout) {
    if (_cancelled) throw http.RequestAbortedException(request.url);
    final stalled = _stalled;
    if (stalled != null) throw stalled;
    return _DriveRead(this, request, ++_started, timeout);
  }

  void _activate(_DriveRead read) {
    _active.add(read);
    _syncCancelPoll();
  }

  void _deactivate(_DriveRead read) {
    if (!_active.remove(read) || _active.isNotEmpty) return;
    _syncCancelPoll();
    final idle = _idle;
    _idle = null;
    idle?.complete();
  }

  void _syncCancelPoll() {
    if (_active.isEmpty || _isCancelled == null) {
      _cancelPoll?.cancel();
      _cancelPoll = null;
      return;
    }
    _cancelPoll ??= Timer.periodic(cancelPollInterval, (_) {
      if (_cancelled) abortAll();
    });
  }

  static bool isDriveFailure(Object error) =>
      error is LibraryMirrorException ||
      error is FileSystemException ||
      error is TimeoutException ||
      (error is http.ClientException && error is! http.RequestAbortedException);
}

/// קריאה אחת מהכונן, מהשליחה ועד סוף הגוף (גם בין התשובה לקריאתו); נחתכת
/// אחרי [timeout] בלי התקדמות, ומסתיימת פעם אחת בלבד.
class _DriveRead {
  _DriveRead(this._monitor, this.request, this.ticket, this.timeout);

  final MirrorReadMonitor _monitor;
  final http.BaseRequest request;
  Uri get url => request.url;
  final int ticket;
  final Duration timeout;
  void Function()? _abort;

  void abort() => _abort?.call();

  /// הקריאה נשארת פעילה אחרי התשובה: [body] מסיים אותה.
  Future<http.StreamedResponse> send(Future<http.StreamedResponse> pending) {
    final result = Completer<http.StreamedResponse>();
    late final Timer stall;
    late final Future<void> drain;
    void end(Object error, [StackTrace? stackTrace]) {
      if (result.isCompleted) return;
      stall.cancel();
      _abort = null;
      _monitor.note(error, request);
      _monitor._deactivate(this);
      result.completeError(error, stackTrace);
    }

    stall = Timer(
      timeout,
      () => end(TimeoutException('mirror read stalled: $url', timeout)),
    );
    _abort = () => end(http.RequestAbortedException(url));
    _monitor._activate(this);
    drain = pending
        .then<void>(
          (response) async {
            if (result.isCompleted) {
              try {
                await response.stream.listen(null).cancel();
              } catch (_) {
                // הקורא כבר קיבל את סיבת העצירה.
              }
              return;
            }
            stall.cancel();
            result.complete(response);
          },
          onError: (Object error, StackTrace stackTrace) {
            if (!result.isCompleted) end(error, stackTrace);
          },
        )
        .whenComplete(() => _monitor._pendingSends.remove(drain));
    _monitor._pendingSends.add(drain);
    return result.future;
  }

  /// [complete] — תשובה מלאה (200/206), שסיומה מוכיח שהכונן התאושש.
  Stream<List<int>> body(Stream<List<int>> source, {required bool complete}) {
    late final StreamController<List<int>> out;
    StreamSubscription<List<int>>? input;
    Timer? stall;
    var ended = false;
    var listened = false;
    var abandoned = false;

    Future<void> release() async {
      try {
        await (input ?? source.listen(null)).cancel();
      } finally {
        _monitor._deactivate(this);
      }
    }

    void end([Object? error, StackTrace? stackTrace]) {
      if (ended) return;
      ended = true;
      stall?.cancel();
      _abort = null;
      if (error == null) {
        if (complete) _monitor._completed(request, ticket);
        _monitor._deactivate(this);
      } else {
        _monitor.note(error, request);
        out.addError(error, stackTrace);
        unawaited(release());
      }
      unawaited(out.close());
    }

    void arm() {
      stall?.cancel();
      stall = Timer(timeout, () {
        if (listened) {
          end(TimeoutException('mirror read stalled: $url', timeout));
          return;
        }
        // גוף שאיש לא קרא אינו כונן תקוע; קורא מאוחר יקבל שגיאה ולא סטרים ריק.
        ended = true;
        abandoned = true;
        _abort = null;
        unawaited(release());
      });
    }

    out = StreamController<List<int>>(
      onListen: () {
        listened = true;
        if (abandoned) {
          // כשל של הקורא ולא של הכונן: אינו נרשם ב-monitor ואינו חוסם קריאות.
          out.addError(
            TimeoutException('mirror body abandoned: $url', timeout),
          );
          unawaited(out.close());
          return;
        }
        if (ended) return;
        arm();
        input = source.listen(
          (chunk) {
            arm();
            out.add(chunk);
          },
          onError: end,
          onDone: end,
          cancelOnError: true,
        );
      },
      // צרכן שעצר אינו כונן תקוע.
      onPause: () {
        stall?.cancel();
        input?.pause();
      },
      onResume: () {
        if (!ended) arm();
        input?.resume();
      },
      // הקריאה נחשבת פעילה עד שהחיבור באמת נסגר.
      onCancel: () async {
        if (ended) return;
        ended = true;
        stall?.cancel();
        _abort = null;
        await release();
      },
    );
    _abort = () => end(http.RequestAbortedException(url));
    arm();
    return out.stream;
  }
}

/// כל קריאה מהמראה נרשמת ב-[MirrorReadMonitor] ונחתכת אחרי [readTimeout] בלי
/// התקדמות; הקוראים אינם מוסיפים timeout משלהם ([callerTimeout]).
class MirrorReadClient extends http.BaseClient implements LocalSourceClient {
  MirrorReadClient(
    this._inner,
    this._monitor, {
    this.readTimeout = const Duration(seconds: 60),
  });

  final http.Client _inner;
  final MirrorReadMonitor _monitor;
  final Duration readTimeout;

  @override
  bool get isLocalSource => isLocalSourceClient(_inner);

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final read = _monitor._begin(request, readTimeout);
    final response = await read.send(_inner.send(request));
    final complete = response.statusCode == 200 || response.statusCode == 206;
    return http.StreamedResponse(
      read.body(response.stream, complete: complete),
      response.statusCode,
      contentLength: response.contentLength,
      request: response.request,
      headers: response.headers,
      isRedirect: response.isRedirect,
      persistentConnection: response.persistentConnection,
      reasonPhrase: response.reasonPhrase,
    );
  }
}
