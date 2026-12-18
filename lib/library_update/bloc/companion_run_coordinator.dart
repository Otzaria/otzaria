import 'dart:async';

/// מסנכרן ריצות של הקבצים הנלווים: שתי ריצות אינן כותבות לאותם קבצים יחד.
class CompanionRunCoordinator {
  CompanionRunCoordinator({this.stopLimit = const Duration(seconds: 2)});

  /// גבול ביטחון: ריצה שבוטלה נקטעת מיד, וחריגה ממנו נדירה.
  final Duration stopLimit;

  Future<void> _lastRun = Future.value();
  Future<void> _writers = Future.value();

  /// מסתיים כשהנלווים של הריצה האחרונה הפסיקו לרוץ.
  Future<void> get lastRunEnded => _lastRun;

  /// פותח ריצה חדשה; חובה לסיים אותה ב-[CompanionRun.finish].
  CompanionRun begin() {
    final previous = _writers;
    final done = Completer<void>();
    _lastRun = done.future;
    _writers = Future.wait([previous, done.future]);
    return CompanionRun._(previous, done, stopLimit);
  }
}

/// ריצת נלווים אחת בתוך [CompanionRunCoordinator].
class CompanionRun {
  CompanionRun._(this._previous, this._done, this._stopLimit);

  final Future<void> _previous;
  final Completer<void> _done;
  final Duration _stopLimit;

  /// `false` כשריצה קודמת עוד כותבת אחרי [CompanionRunCoordinator.stopLimit]:
  /// אז מדלגים ולא כותבים בשתיהן יחד.
  Future<bool> previousStopped() =>
      _previous.then((_) => true).timeout(_stopLimit, onTimeout: () => false);

  void finish() {
    if (!_done.isCompleted) _done.complete();
  }
}
