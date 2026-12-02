import 'dart:async';

import 'package:otzaria/core/error_log_file.dart';
import 'package:pdfrx/pdfrx.dart';

/// העובד לא התקדם בזמן. אפשר לנסות שוב כשהעבודה הנייטיבית תסתיים.
class PdfIndexingWorkerTimeout extends TimeoutException {
  PdfIndexingWorkerTimeout(super.message, [super.duration]);
}

final _deferredCloses = <Future<void>>{};

/// משאירה את הסגירה בבעלות המנוע אם הוא עדיין משתמש במסמך.
Future<void> closeIndexingPdf(
  PdfDocument document, {
  Duration timeout = const Duration(seconds: 5),
}) async {
  final close = document.dispose();
  await close.timeout(
    timeout,
    onTimeout: () {
      _deferredCloses.add(close);
      unawaited(
        close
            .then<void>(
              (_) {},
              onError: (Object error, StackTrace stack) {
                ErrorLogFile.append(
                  title: 'PDF indexing: late document cleanup failed',
                  error: error,
                  stackTrace: stack,
                );
              },
            )
            .whenComplete(() => _deferredCloses.remove(close)),
      );
      throw PdfIndexingWorkerTimeout(
        'PDF indexing: document close timed out',
        timeout,
      );
    },
  );
}

/// פתיחה מוגבלת בזמן שבעלותה נשמרת עד שהמסמך נמסר לצרכן או נסגר.
/// מסמך שנפתח אחרי ביטול או timeout נסגר בלי להתחיל לחלץ ממנו טקסט.
Future<PdfDocument?> openIndexingPdf({
  required Future<PdfDocument> Function() open,
  required bool Function() isCancelled,
  Duration timeout = const Duration(seconds: 60),
}) async {
  if (isCancelled()) return null;
  if (_deferredCloses.isNotEmpty) {
    throw PdfIndexingWorkerTimeout(
      'PDF indexing: previous document is closing',
    );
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
