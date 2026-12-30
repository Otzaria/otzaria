import 'dart:async';

/// מריץ פעולות על אותו מזהה בזו אחר זו: בדיווחים, כדי ששליחה ידנית ושליחה
/// מהתור לא ישלחו אותו פעמיים, ובתוספים, כדי שהתקנה והסרה לא ישתלבו.
class ReportOperationLock {
  final Map<String, Future<void>> _tails = {};

  Future<T> run<T>(String id, Future<T> Function() action) async {
    final previous = _tails[id];
    final release = Completer<void>();
    final tail = release.future;
    _tails[id] = tail;
    await previous;
    try {
      return await action();
    } finally {
      if (identical(_tails[id], tail)) _tails.remove(id);
      release.complete();
    }
  }
}
