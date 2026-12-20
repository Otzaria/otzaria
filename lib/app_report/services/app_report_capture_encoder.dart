import 'dart:async';
import 'dart:isolate';

/// קידוד לכידה אחד בכל רגע עבור סשן דיווח, עם אימות יציאת ה-isolate.
class AppReportCaptureEncoder {
  Isolate? _worker;
  Future<void>? _workerExit;
  bool _cancelled = false;

  bool get isCancelled => _cancelled;

  Future<R> run<M, R>(R Function(M) encode, M message) async {
    if (_cancelled || _workerExit != null) {
      throw StateError('Report encoder is unavailable');
    }
    final exit = Completer<void>();
    final result = Completer<List<Object?>?>();
    List<Object?>? response;
    // אותו port שומר על הסדר בין התוצאה האחרונה לבין הודעת היציאה.
    final port = RawReceivePort((Object? message) {
      if (message == null) {
        result.complete(response);
      } else {
        response = message as List<Object?>;
      }
    });
    _workerExit = exit.future;
    try {
      final worker = _worker = await Isolate.spawn(
        _encode<M, R>,
        (port.sendPort, encode, message),
        onError: port.sendPort,
        onExit: port.sendPort,
        errorsAreFatal: true,
        debugName: 'AppReportEncode',
      );
      if (_cancelled) worker.kill(priority: Isolate.immediate);
      final reply = await result.future;
      if (_cancelled || reply == null) {
        throw StateError('Report encoder exited without a result');
      }
      if (reply.length == 1) return reply.single as R;
      final error = RemoteError(reply[0].toString(), reply[1].toString());
      Error.throwWithStackTrace(error, error.stackTrace);
    } finally {
      port.close();
      _worker = null;
      _workerExit = null;
      exit.complete();
    }
  }

  /// מבטל גם לפני קבלת ידית ה-isolate ומחזיר אישור יציאה כשיש עבודה.
  Future<void>? cancel() {
    if (!_cancelled) {
      _cancelled = true;
      _worker?.kill(priority: Isolate.immediate);
    }
    return _workerExit;
  }

  static void _encode<M, R>((SendPort, R Function(M), M) request) {
    final (port, encode, message) = request;
    Isolate.exit(port, [encode(message)]);
  }
}
