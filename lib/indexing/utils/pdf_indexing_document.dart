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
Future<void> closeIndexingPdf(
  PdfDocument document, {
  Duration timeout = const Duration(seconds: 5),
}) async {
  var timedOut = false;
  late final Future<void> boundedClose;
  boundedClose = Future<void>.sync(document.dispose)
      .whenComplete(() => _pendingCloses.remove(boundedClose))
      .catchError((Object error, StackTrace stackTrace) {
        if (!timedOut) {
          Error.throwWithStackTrace(
            PdfIndexingDocumentCloseFailure(error),
            stackTrace,
          );
        }
        try {
          ErrorLogFile.appendInBackground(
            title: 'PDF indexing: late document cleanup failed',
            error: error,
            stackTrace: stackTrace,
          );
        } catch (_) {
          // שגיאת הסגירה כבר דווחה דרך מגבלת הזמן.
        }
      })
      .timeout(
        timeout,
        onTimeout: () {
          timedOut = true;
          throw PdfIndexingWorkerTimeout(
            'PDF indexing: document close timed out',
            timeout,
          );
        },
      );
  _pendingCloses.add(boundedClose);
  await boundedClose;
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
    await Future.wait(_pendingCloses, eagerError: true);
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
