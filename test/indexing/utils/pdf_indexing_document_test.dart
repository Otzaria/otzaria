import 'dart:async';
import 'dart:ffi';
import 'dart:io';

import 'package:fake_async/fake_async.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/core/error_log_file.dart';
import 'package:otzaria/data/data_providers/tantivy_data_provider.dart';
import 'package:otzaria/indexing/repository/indexing_repository.dart';
import 'package:otzaria/indexing/utils/pdf_indexing_document.dart';
import 'package:otzaria/indexing/utils/pdf_page_text_batches.dart';
import 'package:otzaria/models/books.dart';
import 'package:pdfrx/pdfrx.dart';

class _Document extends Fake implements PdfDocument {
  int disposals = 0;
  Completer<void>? closeGate;
  Object? closeError;
  @override
  final pages = <PdfPage>[];

  @override
  Stream<PdfDocumentEvent> get events => const Stream.empty();

  @override
  Future<List<PdfOutlineNode>> loadOutline() async => [];

  @override
  Future<T> useNativeDocumentHandle<T>(
    FutureOr<T> Function(int nativeDocumentHandle) task,
  ) async => task(1);

  @override
  Future<void> dispose() async {
    disposals++;
    await closeGate?.future;
    if (closeError case final error?) throw error;
  }
}

class _Page extends Fake implements PdfPage {}

/// מנת טקסט שרצה ב-worker: הטסט מכתיב מתי היא מסתיימת ובודק את דגל הביטול.
class _RunningBatch {
  final started = Completer<PdfTextBatchRequest>();
  final texts = Completer<List<String>>();
}

class _Backend extends Fake implements PdfrxEntryFunctions {
  _Backend(this.document);

  final PdfDocument document;
  final batch = _RunningBatch();

  @override
  Future<PdfDocument> openFile(
    String filePath, {
    PdfPasswordProvider? passwordProvider,
    bool firstAttemptByEmptyPassword = true,
    bool useProgressiveLoading = false,
  }) async => document;

  @override
  Future<R> compute<M, R>(
    FutureOr<R> Function(M message) callback,
    M message,
  ) async {
    batch.started.complete(message as PdfTextBatchRequest);
    return await batch.texts.future as R;
  }
}

class _IndexingProvider extends Fake implements TantivyDataProvider {
  @override
  final isIndexing = ValueNotifier(true);
}

class _CancellationNotifier extends ValueNotifier<bool> {
  _CancellationNotifier() : super(false);

  bool get isObserved => hasListeners;
}

void main() {
  Future<
    ({
      IndexingRepository repository,
      _Backend backend,
      Future<PdfExtraction> result,
    })
  >
  startExtraction(_Document document) async {
    final directory = Directory.systemTemp.createTempSync('pdf_extract_');
    final file = File('${directory.path}/book.pdf')..createSync();
    final previousBackend = PdfrxEntryFunctions.instance;
    addTearDown(() {
      PdfrxEntryFunctions.instance = previousBackend;
      directory.deleteSync(recursive: true);
    });
    final backend = _Backend(document);
    PdfrxEntryFunctions.instance = backend;
    final repository = IndexingRepository(_IndexingProvider());
    return (
      repository: repository,
      backend: backend,
      result: repository.extractPdfPagesGuarded(
        PdfBook(title: 'ספר לבדיקה', path: file.path),
      ),
    );
  }

  test('ביטול מגיע ל-worker מיד, ותוצאה נייטיבית מאוחרת נזרקת', () async {
    final document = _Document()..pages.add(_Page());
    final extraction = await startExtraction(document);
    final batch = extraction.backend.batch;

    final request = await batch.started.future.timeout(
      const Duration(seconds: 5),
    );
    extraction.repository.cancelIndexing();
    final cancelledImmediately = Pointer<Bool>.fromAddress(
      request.cancelFlag,
    ).value;
    expect(document.disposals, 0);
    batch.texts.complete(['טקסט מאוחר']);
    final result = await extraction.result;
    expect(cancelledImmediately, isTrue);
    expect(result.error, isNull);
    expect(result.pages, isEmpty);
    expect(document.disposals, 1);
  });

  test('כשל סגירה משאיר את שגיאת החילוץ הראשונית', () async {
    final document = _Document()
      ..pages.add(_Page())
      ..closeError = StateError('close failed');
    final extraction = await startExtraction(document);
    final batch = extraction.backend.batch;
    await batch.started.future.timeout(const Duration(seconds: 5));
    final workerTimeout = PdfIndexingWorkerTimeout('worker stalled');
    batch.texts.completeError(workerTimeout);
    final result = await extraction.result;
    expect(result.error, same(workerTimeout));
    expect(result.pages, isEmpty);
    expect(document.disposals, 1);
  });

  test('כשל סגירה מיידי נשאר לניסיון חוזר', () async {
    final document = _Document()..closeError = StateError('close failed');
    final extraction = await startExtraction(document);
    final result = await extraction.result;
    expect(result.error, isA<PdfIndexingDocumentCloseFailure>());
    final failure = IndexingRepository.classifyPdfExtractionFailureForTesting(
      PdfBook(title: 'ספר לבדיקה', path: 'book.pdf'),
      result.error!,
    );
    expect(failure.isRetryable, isTrue);
    expect(document.disposals, 1);
  });

  test('חילוץ שהצליח נשמר גם כשסגירת המסמך איטית (issue #6742)', () async {
    final document = _Document()
      ..pages.add(_Page())
      ..closeGate = Completer<void>();
    addTearDown(() {
      if (!document.closeGate!.isCompleted) document.closeGate!.complete();
    });
    final extraction = await startExtraction(document);
    final batch = extraction.backend.batch;
    await batch.started.future.timeout(const Duration(seconds: 5));
    batch.texts.complete(['טקסט הספר']);
    final result = await extraction.result;
    expect(result.error, isNull);
    expect(result.pages.map((page) => page.text), ['טקסט הספר']);
    expect(document.disposals, 1);
  });

  test('המסמך נסגר רק אחרי שעבודת ה-worker שוחררה, והפתיחה הבאה ממתינה', () {
    fakeAsync((clock) {
      final released = Completer<void>();
      final document = _Document();
      final next = _Document();
      PdfDocument? received;
      var opens = 0;
      closeIndexingPdf(document, beforeDispose: () => released.future);
      openIndexingPdf(
        open: () async {
          opens++;
          return next;
        },
        isCancelled: () => false,
      ).then((value) => received = value);
      clock.elapse(const Duration(seconds: 10));
      expect(document.disposals, 0);
      expect(opens, 0);

      released.complete();
      clock.flushMicrotasks();
      expect(document.disposals, 1);
      expect(received, same(next));
      expect(opens, 1);
      closeIndexingPdf(next);
      clock.flushMicrotasks();
      expect(next.disposals, 1);
      expect(clock.pendingTimers, isEmpty);
    });
  });

  test('סגירה תקועה משחררת את האינדוקס ופתיחה חוזרת אחרי שתושלם', () {
    fakeAsync((clock) {
      final document = _Document()..closeGate = Completer<void>();
      final next = _Document();
      final errors = <Object>[];
      var opens = 0;
      var released = false;
      final received = <PdfDocument?>[];
      Future<PdfDocument?> openNext() => openIndexingPdf(
        open: () async {
          opens++;
          return next;
        },
        isCancelled: () => false,
      );

      closeIndexingPdf(document).then((_) => released = true);
      openNext().then(received.add, onError: errors.add);
      clock.elapse(const Duration(seconds: 4));
      expect(released, isFalse);
      expect(document.disposals, 1);
      clock.elapse(const Duration(seconds: 1));
      expect(released, isTrue);

      // פתיחה בזמן שהסגירה עדיין רצה ממתינה לה ואינה נכשלת מיד.
      openNext().then(received.add, onError: errors.add);
      clock.elapse(const Duration(seconds: 20));
      expect(opens, 0);
      expect(errors, isEmpty);
      expect(received, isEmpty);

      document.closeGate!.complete();
      clock.flushMicrotasks();
      expect(received, [same(next), same(next)]);
      expect(opens, 2);
      expect(document.disposals, 1);
      expect(errors, isEmpty);
      closeIndexingPdf(next);
      clock.flushMicrotasks();
      expect(next.disposals, 1);
      expect(clock.pendingTimers, isEmpty);
    });
  });

  test('סגירה תקועה חוסמת ספרים עוקבים בחלון המתנה אחד', () {
    fakeAsync((clock) {
      final document = _Document()..closeGate = Completer<void>();
      final errors = <Object>[];
      var opens = 0;
      closeIndexingPdf(document);
      Future<PdfDocument?> openNext({
        Duration timeout = const Duration(seconds: 60),
      }) => openIndexingPdf(
        open: () async {
          opens++;
          return _Document();
        },
        isCancelled: () => false,
        timeout: timeout,
      );
      void startBlockedOpen() {
        openNext().then<void>(
          (_) => fail('Expected open timeout'),
          onError: errors.add,
        );
      }

      startBlockedOpen();
      clock.elapse(const Duration(seconds: 59));
      expect(errors, isEmpty);
      Object? shortError;
      openNext(timeout: const Duration(milliseconds: 2)).then<void>(
        (_) => fail('Expected short open timeout'),
        onError: (Object error) => shortError = error,
      );
      clock.elapse(const Duration(milliseconds: 1));
      expect(shortError, isNull);
      clock.elapse(const Duration(milliseconds: 1));
      expect(shortError, isA<PdfIndexingWorkerTimeout>());
      expect(errors, isEmpty);
      clock.elapse(const Duration(seconds: 1));
      expect(errors, hasLength(1));
      startBlockedOpen();
      clock.flushMicrotasks();
      expect(errors, hasLength(2));
      expect(errors, everyElement(isA<PdfIndexingWorkerTimeout>()));
      expect(opens, 0);
      document.closeGate!.complete();
      clock.flushMicrotasks();
      expect(opens, 0);
      openNext();
      clock.flushMicrotasks();
      expect(opens, 1);
      expect(clock.pendingTimers, isEmpty);
    });
  });

  test('ביטול מעיר את ההמתנה ומשאיר את הסגירה בבעלות המנוע', () {
    fakeAsync((clock) {
      final document = _Document()..closeGate = Completer<void>();
      final cancelled = _CancellationNotifier();
      final received = <PdfDocument?>[];
      final next = _Document();
      var opens = 0;
      Future<PdfDocument?> openNext() => openIndexingPdf(
        open: () async {
          opens++;
          return next;
        },
        isCancelled: () => cancelled.value,
        cancellationChanges: cancelled,
      );

      closeIndexingPdf(document);
      clock.elapse(const Duration(seconds: 5));
      openNext().then(received.add);
      clock.flushMicrotasks();
      expect(opens, 0);
      expect(received, isEmpty);
      cancelled.value = true;
      clock.flushMicrotasks();
      expect(received, [null]);
      expect(cancelled.isObserved, isFalse);
      expect(opens, 0);

      cancelled.value = false;
      openNext().then(received.add);
      clock.flushMicrotasks();
      expect(opens, 0);
      document.closeGate!.complete();
      clock.flushMicrotasks();
      expect(received, [null, same(next)]);
      expect(opens, 1);
      expect(cancelled.isObserved, isFalse);
      cancelled.dispose();
      expect(clock.pendingTimers, isEmpty);
    });
  });

  test('פתיחה בזמן מעבירה בעלות לצרכן בלבד', () {
    fakeAsync((clock) {
      final document = _Document();
      PdfDocument? received;
      openIndexingPdf(
        open: () async => document,
        isCancelled: () => false,
      ).then((value) => received = value);
      clock.flushMicrotasks();
      expect(received, same(document));
      clock.elapse(const Duration(minutes: 2));
      expect(document.disposals, 0);
      received!.dispose();
      clock.flushMicrotasks();
      expect(document.disposals, 1);
    });
  });

  test('מסמך שנפתח אחרי timeout נסגר בדיוק פעם אחת', () {
    fakeAsync((clock) {
      final opening = Completer<PdfDocument>();
      final document = _Document();
      Object? error;
      openIndexingPdf(
        open: () => opening.future,
        isCancelled: () => false,
      ).then<void>(
        (_) => fail('A late document must not reach the consumer'),
        onError: (Object value, StackTrace _) => error = value,
      );
      clock.elapse(const Duration(seconds: 60));
      expect(error, isA<TimeoutException>());
      expect(document.disposals, 0);
      opening.complete(document);
      clock.flushMicrotasks();
      expect(document.disposals, 1);
      clock.elapse(const Duration(minutes: 2));
      expect(document.disposals, 1);
    });
  });

  test('פתיחה חדשה ממתינה לניקוי מסמך שנפתח אחרי timeout', () {
    fakeAsync((clock) {
      final opening = Completer<PdfDocument>();
      final document = _Document()..closeGate = Completer<void>();
      final next = _Document();
      Object? firstError;
      PdfDocument? received;
      var opens = 0;
      openIndexingPdf(
        open: () => opening.future,
        isCancelled: () => false,
        timeout: const Duration(seconds: 1),
      ).then<void>(
        (_) => fail('Expected open timeout'),
        onError: (Object error) => firstError = error,
      );
      clock.elapse(const Duration(seconds: 1));
      expect(firstError, isA<TimeoutException>());

      openIndexingPdf(
        open: () async {
          opens++;
          return next;
        },
        isCancelled: () => false,
      ).then((value) => received = value);
      clock.flushMicrotasks();
      expect(opens, 0);
      opening.complete(document);
      clock.flushMicrotasks();
      expect(document.disposals, 1);
      expect(opens, 0);

      document.closeGate!.complete();
      clock.flushMicrotasks();
      expect(received, same(next));
      expect(opens, 1);
      expect(document.disposals, 1);
      expect(clock.pendingTimers, isEmpty);
    });
  });

  test('ביטול לפני הפתיחה לא מזניק עבודה', () async {
    var opens = 0;
    final result = await openIndexingPdf(
      open: () async {
        opens++;
        return _Document();
      },
      isCancelled: () => true,
    );
    expect(result, isNull);
    expect(opens, 0);
  });

  test('ביטול במהלך פתיחה ממתין לסגירה בלי להעביר מסמך לצרכן', () {
    fakeAsync((clock) {
      final opening = Completer<PdfDocument>();
      final document = _Document()..closeGate = Completer<void>();
      var cancelled = false;
      var completed = false;
      openIndexingPdf(
        open: () => opening.future,
        isCancelled: () => cancelled,
      ).then((value) {
        expect(value, isNull);
        completed = true;
      });
      cancelled = true;
      opening.complete(document);
      clock.flushMicrotasks();
      expect(document.disposals, 1);
      expect(completed, isFalse);
      document.closeGate!.complete();
      clock.flushMicrotasks();
      expect(completed, isTrue);
      expect(document.disposals, 1);
    });
  });

  test('כשל פתיחה בזמן נשמר וכשל מאוחר אינו שגיאה ללא מטפל', () {
    fakeAsync((clock) {
      final failure = StateError('open failed');
      Object? received;
      openIndexingPdf(
        open: () => Future.error(failure),
        isCancelled: () => false,
      ).then<void>(
        (_) => fail('Expected open failure'),
        onError: (Object error, StackTrace _) => received = error,
      );
      clock.flushMicrotasks();
      expect(received, same(failure));

      final opening = Completer<PdfDocument>();
      openIndexingPdf(
        open: () => opening.future,
        isCancelled: () => false,
      ).then<void>(
        (_) => fail('Expected timeout'),
        onError: (Object error, StackTrace _) => received = error,
      );
      clock.elapse(const Duration(seconds: 60));
      expect(received, isA<TimeoutException>());
      opening.completeError(failure);
      clock.flushMicrotasks();
    });
  });

  test('כשל סגירה אחרי timeout נרשם בלי שגיאה ללא מטפל', () {
    final dataRoot = Directory.systemTemp.createTempSync('pdf_indexing_');
    final previousDataRoot = AppPaths.cachedDataRootPath;
    AppPaths.debugOverrideDataRootPath(dataRoot.path);
    try {
      fakeAsync((clock) {
        final opening = Completer<PdfDocument>();
        final document = _Document()..closeError = StateError('close failed');
        openIndexingPdf(
          open: () => opening.future,
          isCancelled: () => false,
        ).then<void>(
          (_) => fail('Expected timeout'),
          onError: (Object error, StackTrace _) {
            expect(error, isA<TimeoutException>());
          },
        );
        clock.elapse(const Duration(seconds: 60));
        opening.complete(document);
        clock.flushMicrotasks();
        expect(document.disposals, 1);
        expect(
          ErrorLogFile.resolveFile().readAsStringSync(),
          contains('PDF indexing: late document cleanup failed'),
        );
      });
    } finally {
      AppPaths.debugOverrideDataRootPath(previousDataRoot);
      dataRoot.deleteSync(recursive: true);
    }
  });

  test('כשל סגירה בעת ביטול לפני timeout מועבר לצרכן', () async {
    final opening = Completer<PdfDocument>();
    final failure = StateError('close failed');
    final document = _Document()..closeError = failure;
    var cancelled = false;
    final result = openIndexingPdf(
      open: () => opening.future,
      isCancelled: () => cancelled,
    );
    final assertion = expectLater(result, throwsA(same(failure)));
    cancelled = true;
    opening.complete(document);
    await assertion;
    expect(document.disposals, 1);
  });

  test('50 פתיחות מאוחרות אינן משאירות מסמכים יתומים', () {
    fakeAsync((clock) {
      final documents = <_Document>[];
      for (var i = 0; i < 50; i++) {
        final opening = Completer<PdfDocument>();
        final document = _Document();
        documents.add(document);
        openIndexingPdf(
          open: () => opening.future,
          isCancelled: () => false,
        ).then<void>(
          (_) => fail('Expected timeout'),
          onError: (Object error, StackTrace _) {
            expect(error, isA<TimeoutException>());
          },
        );
        clock.elapse(const Duration(seconds: 60));
        opening.complete(document);
        clock.flushMicrotasks();
      }
      expect(documents.map((doc) => doc.disposals), everyElement(1));
      expect(clock.pendingTimers, isEmpty);
    });
  });
}
