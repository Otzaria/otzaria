import 'dart:async';

import 'package:flutter/foundation.dart';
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

const _openTimeout = Duration(seconds: 60);
_PendingPdfWork? _pendingPdfWork;

class _PendingPdfWork {
  final _idle = Completer<bool>();
  int _operations = 0;

  // כל הספרים שממתינים לאותה עבודה חולקים חלון המתנה אחד.
  late final Future<bool> ready = _idle.future.timeout(
    _openTimeout,
    onTimeout: () => false,
  );

  Future<T> run<T>(Future<T> Function() action) {
    _operations++;
    void finished() {
      if (--_operations != 0) return;
      _pendingPdfWork = null;
      _idle.complete(true);
    }

    final operation = Completer<T>();
    unawaited(
      operation.future.then<void>(
        (_) => finished(),
        onError: (Object _) => finished(),
      ),
    );
    operation.complete(Future.sync(action));
    return operation.future;
  }
}

/// משאירה את הסגירה בבעלות המנוע אם הוא עדיין משתמש במסמך.
/// סגירה איטית נרשמת ביומן אחרי [timeout], והפתיחה הבאה ממתינה לה.
/// [beforeDispose] משחרר עבודה שאינה במעקב pdfrx, באותה בעלות ולפני הסגירה.
Future<void> closeIndexingPdf(
  PdfDocument document, {
  Future<void> Function()? beforeDispose,
  Duration timeout = const Duration(seconds: 5),
}) async {
  var timedOut = false;
  final close = (_pendingPdfWork ??= _PendingPdfWork())
      .run(
        beforeDispose == null
            ? document.dispose
            : () async {
                try {
                  await beforeDispose();
                } finally {
                  await document.dispose();
                }
              },
      )
      .catchError(
        (Object error, StackTrace stackTrace) {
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
        },
      );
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
  Listenable? cancellationChanges,
  Duration timeout = _openTimeout,
}) async {
  if (isCancelled()) return null;
  if (_pendingPdfWork != null) {
    final interrupted = Completer<bool>();
    void interrupt() {
      if (!interrupted.isCompleted) interrupted.complete(false);
    }

    void onCancellationChanged() {
      if (isCancelled()) interrupt();
    }

    final deadline = timeout < _openTimeout ? Timer(timeout, interrupt) : null;
    cancellationChanges?.addListener(onCancellationChanged);
    try {
      for (var work = _pendingPdfWork; work != null; work = _pendingPdfWork) {
        final ready = await Future.any([
          work.ready,
          if (deadline != null || cancellationChanges != null)
            interrupted.future,
        ]);
        if (isCancelled()) return null;
        if (!ready) {
          throw PdfIndexingWorkerTimeout(
            'PDF indexing: previous document operation timed out',
            deadline != null ? timeout : _openTimeout,
          );
        }
      }
    } finally {
      deadline?.cancel();
      cancellationChanges?.removeListener(onCancellationChanged);
    }
  }
  var abandoned = false;
  final ownedOpen = (_pendingPdfWork ??= _PendingPdfWork()).run<PdfDocument?>(
    () async {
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
    },
  );
  return ownedOpen.timeout(
    timeout,
    onTimeout: () {
      abandoned = true;
      throw TimeoutException('PDF indexing: document open timed out', timeout);
    },
  );
}
