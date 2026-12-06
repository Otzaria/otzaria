import 'dart:async';

import 'package:otzaria/core/error_log_file.dart';
import 'package:pdfrx/pdfrx.dart';

/// העובד לא התקדם בזמן. אפשר לנסות שוב כשהעבודה הנייטיבית תסתיים.
class PdfIndexingWorkerTimeout extends TimeoutException {
  PdfIndexingWorkerTimeout(super.message, [super.duration]);
}

/// סגירת מסמך נכשלה, גם אם הקובץ עצמו קריא.
class PdfIndexingDocumentCloseFailure implements Exception {
  const PdfIndexingDocumentCloseFailure(this.cause);

  final Object cause;

  @override
  String toString() => 'PDF indexing: document close failed: $cause';
}

final _pendingCloses = <Future<void>>{};

/// משאירה את הסגירה בבעלות המנוע אם הוא עדיין משתמש במסמך.
/// סגירה איטית אינה כשל של הספר: אחרי [timeout] היא נרשמת ביומן ונשארת
/// ב-[_pendingCloses], והפתיחה הבאה ממתינה לה.
Future<void> closeIndexingPdf(
  PdfDocument document, {
  Duration timeout = const Duration(seconds: 5),
}) async {
  var timedOut = false;
  late final Future<void> close;
  close = Future<void>.sync(document.dispose)
      .whenComplete(() => _pendingCloses.remove(close))
      .catchError((Object error, StackTrace stackTrace) {
        if (!timedOut) {
          Error.throwWithStackTrace(
            PdfIndexingDocumentCloseFailure(error),
            stackTrace,
          );
        }
        _logInBackground(
          'PDF indexing: late document cleanup failed',
          error,
          stackTrace,
        );
      });
  _pendingCloses.add(close);
  await close.timeout(
    timeout,
    onTimeout: () {
      timedOut = true;
      _logInBackground(
        'PDF indexing: document close timed out',
        PdfIndexingWorkerTimeout('document close still pending', timeout),
        StackTrace.current,
      );
    },
  );
}

void _logInBackground(String title, Object error, StackTrace stackTrace) {
  try {
    ErrorLogFile.appendInBackground(
      title: title,
      error: error,
      stackTrace: stackTrace,
    );
  } catch (_) {
    // רישום ביומן לא יכשיל את האינדוקס.
  }
}

/// פתיחה מוגבלת בזמן שבעלותה נשמרת עד שהמסמך נמסר לצרכן או נסגר.
/// מסמך שנפתח אחרי ביטול או timeout נסגר בלי להתחיל לחלץ ממנו טקסט.
Future<PdfDocument?> openIndexingPdf({
  required Future<PdfDocument> Function() open,
  required bool Function() isCancelled,
  Duration timeout = const Duration(seconds: 60),
}) async {
  if (isCancelled()) return null;
  while (_pendingCloses.isNotEmpty) {
    // כשל סגירה שייך למסמך הקודם וכבר דווח לו.
    await Future.wait([
      for (final close in _pendingCloses) close.catchError((Object _) {}),
    ]).timeout(
      timeout,
      onTimeout: () => throw PdfIndexingWorkerTimeout(
        'PDF indexing: previous document close timed out',
        timeout,
      ),
    );
    if (isCancelled()) return null;
  }
  var abandoned = false;
  final ownedOpen = () async {
    final document = await open();
    if (!abandoned && !isCancelled()) return document;
    try {
      await document.dispose();
    } catch (error, stackTrace) {
      if (!abandoned) rethrow;
      ErrorLogFile.append(
        title: 'PDF indexing: late document cleanup failed',
        error: error,
        stackTrace: stackTrace,
      );
    }
    return null;
  }();
  return ownedOpen.timeout(
    timeout,
    onTimeout: () {
      abandoned = true;
      throw TimeoutException('PDF indexing: document open timed out', timeout);
    },
  );
}
