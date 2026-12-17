import 'package:otzaria/core/error_log_file.dart';

typedef GoogleCalendarFailureWriter = void Function({
  required String title,
  required Object error,
  Map<String, String?> details,
});

/// המקטע `googleCalendar` בדוח: מצב הסנכרון מה-cubit הפעיל, וכשלי כתיבה
/// ל-Google, שנרשמים גם ב-errors.txt.
class GoogleCalendarDiagnostics {
  GoogleCalendarDiagnostics({
    DateTime Function()? now,
    GoogleCalendarFailureWriter? writeLog,
  }) : _now = now ?? DateTime.now,
       _writeLog = writeLog ?? _appendToErrorLog;

  static GoogleCalendarDiagnostics instance = GoogleCalendarDiagnostics();

  final DateTime Function() _now;
  final GoogleCalendarFailureWriter _writeLog;
  final List<Map<String, Object?> Function()> _states = [];
  Map<String, Object?>? _lastWriteFailure;
  int _writeFailures = 0;

  /// כל חלון מחבר cubit משלו; הדוח מציג את הראשון שעדיין פתוח.
  void attach(Map<String, Object?> Function() state) => _states.add(state);

  void detach(Map<String, Object?> Function() state) => _states.remove(state);

  /// [operation] הוא `upsert` או `export`; [events] — כמה אירועים לא נכתבו.
  void writeFailed(String operation, Object error, {int events = 1}) {
    _writeFailures += events;
    _lastWriteFailure = {
      'at': _now().toUtc().toIso8601String(),
      'operation': operation,
      'events': events,
      'error': '$error',
    };
    try {
      _writeLog(
        title: 'Google Calendar write failed',
        error: error,
        details: {'Operation': operation, 'Events': '$events'},
      );
    } catch (_) {}
  }

  /// `null` כשאין cubit פעיל ולא היה כשל — אין מה לדווח.
  Map<String, dynamic>? collect() {
    final stateProvider = _states.firstOrNull;
    if (stateProvider == null && _writeFailures == 0) return null;
    Map<String, Object?>? state;
    try {
      state = stateProvider?.call();
    } catch (error) {
      state = {'error': error.runtimeType.toString()};
    }
    return {
      ...?state,
      if (_states.length > 1) 'cubits': _states.length,
      'writeFailures': _writeFailures,
      'lastWriteFailure': ?_lastWriteFailure,
    };
  }

  static void _appendToErrorLog({
    required String title,
    required Object error,
    Map<String, String?> details = const {},
  }) => ErrorLogFile.appendInBackground(
    title: title,
    error: error,
    details: details,
  );
}
