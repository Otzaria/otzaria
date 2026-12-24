import 'dart:async';

/// מריץ פעולות על אותו דיווח בזו אחר זו, כדי ששליחה ידנית ושליחה מהתור לא
/// ישלחו אותו פעמיים.
class ReportOperationLock {
  final Map<String, Future<void>> _tails = {};

  Future<T> run<T>(String reportId, Future<T> Function() action) async {
    final previous = _tails[reportId];
    final release = Completer<void>();
    final tail = release.future;
    _tails[reportId] = tail;
    await previous;
    try {
      return await action();
    } finally {
      if (identical(_tails[reportId], tail)) _tails.remove(reportId);
      release.complete();
    }
  }
}
