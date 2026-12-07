import 'package:otzaria/core/error_log_file.dart';

/// משכי השלבים של ריצת עדכון אחת, שנכתבים בסופה לשורה אחת ב-errors.txt —
/// כדי להשוות עדכון מהרשת לעדכון מהכונן על אותה ספרייה.
class LibraryUpdateTimings {
  LibraryUpdateTimings() : _total = Stopwatch()..start();

  static const logTitle = 'Library update timing';

  final Stopwatch _total;
  final _lines = <String>[];
  var _measured = 0;

  /// כותרת הריצה: סוג התוכנית, מספר הצעדים והגדלים.
  void describe(String text) => _lines.add(text);

  void record(String label, Duration duration) {
    _measured++;
    _lines.add(_line(label, duration));
  }

  /// מודד את [action] גם כשהיא נכשלת.
  Future<T> measure<T>(String label, Future<T> Function() action) async {
    final timer = Stopwatch()..start();
    try {
      return await action();
    } finally {
      record(label, timer.elapsed);
    }
  }

  /// שעון תת-השלבים של ה-apply: כל [StageClock.enter] סוגר את השלב הקודם.
  StageClock stageClock(String prefix) => StageClock._(this, prefix);

  /// האם נמדד משהו; ריצה שבוטלה לפני שהתחילה אינה כותבת שורה.
  bool get hasMeasurements => _measured > 0;

  String summary() => [..._lines, _line('total', _total.elapsed)].join('\n');

  /// נכתב ברקע, כמו שאר רישומי העדכון; [outcome] מסביר איך הריצה נגמרה.
  void writeToLog(String outcome) {
    if (!hasMeasurements) return;
    try {
      ErrorLogFile.appendInBackground(
        title: logTitle,
        error: outcome,
        details: {'Timings': summary()},
      );
    } catch (_) {}
  }

  static String _line(String label, Duration duration) =>
      '${_format(duration).padLeft(9)}  $label';

  static String _format(Duration duration) {
    final seconds = duration.inMilliseconds / 1000;
    if (seconds < 60) return '${seconds.toStringAsFixed(1)}s';
    final minutes = duration.inMinutes;
    final rest = (seconds - minutes * 60).round();
    return '${minutes}m${rest.toString().padLeft(2, '0')}s';
  }
}

/// מודד את משך כל תת-שלב של `PatchApplier.onStage` עד השלב הבא.
class StageClock {
  StageClock._(this._timings, this._prefix);

  final LibraryUpdateTimings _timings;
  final String _prefix;
  String? _stage;
  final _timer = Stopwatch();

  void enter(String stage) {
    close();
    _stage = stage;
    _timer
      ..reset()
      ..start();
  }

  /// סוגר את השלב הפתוח; בטוח לקרוא לו שוב.
  void close() {
    final stage = _stage;
    if (stage == null) return;
    _stage = null;
    _timer.stop();
    _timings.record('$_prefix.$stage', _timer.elapsed);
  }
}
