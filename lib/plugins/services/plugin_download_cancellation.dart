import 'dart:async';

import 'package:http/http.dart' as http;

/// ביטול של הורדה אחת, עם גבול סיום שאינו מבטל קובץ שכבר הושלם.
class PluginDownloadCancellation {
  final _abort = Completer<void>();
  final _cancellations = StreamController<void>.broadcast(sync: true);
  bool _settled = false;

  Future<void> get abortTrigger => _abort.future;
  bool get isCancelled => _abort.isCompleted;

  bool cancel() {
    if (_settled || isCancelled) return false;
    _abort.complete();
    _cancellations.add(null);
    return true;
  }

  void throwIfCancelled() {
    if (isCancelled) throw http.RequestAbortedException();
  }

  /// המתנה להרשאה או למסירת progress ניתנת לביטול בלי לצבור מאזיני Future.
  Future<T> wait<T>(Future<T> work) async {
    final cancelled = Completer<T>();
    StreamSubscription<void>? subscription;
    if (isCancelled) {
      cancelled.completeError(http.RequestAbortedException());
    } else {
      subscription = _cancellations.stream.listen((_) {
        cancelled.completeError(http.RequestAbortedException());
      });
    }
    try {
      return await Future.any([cancelled.future, work]);
    } finally {
      await subscription?.cancel();
    }
  }

  void complete() {
    throwIfCancelled();
    _settled = true;
    unawaited(_cancellations.close());
  }

  void dispose() {
    if (_settled) return;
    cancel();
    _settled = true;
    unawaited(_cancellations.close());
  }
}
