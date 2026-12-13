import 'package:otzaria/indexing/models/pdf_indexing_progress.dart';

import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/indexing/repository/indexing_repository.dart';
import 'package:otzaria/models/books.dart';

void main() {
  test('חיווי מפריד בין סריקת עמודים לניסיונות חוזרים ומגביל כל שלב', () {
    fakeAsync((clock) {
      final reports = <PdfIndexingProgress>[];
      final attempts = <int, int>{};
      ({Map<int, String> texts, int droppedPages})? result;
      IndexingRepository.extractPageTextsWithRetry(
        pageCount: 8,
        loadPageText: (index) async {
          final attempt = attempts.update(
            index,
            (n) => n + 1,
            ifAbsent: () => 1,
          );
          await Future<void>.delayed(const Duration(milliseconds: 100));
          return attempt == 1 ? null : 'עמוד $index';
        },
        beforeEachPage: () async => true,
        progressElapsed: () => clock.elapsed,
        onProgress: (value) => reports.add(value!),
      ).then((value) => result = value);
      clock.elapse(const Duration(seconds: 2));
      expect(result!.texts.length, 8);
      expect(result!.droppedPages, 0);
      expect(attempts.values, everyElement(2));
      for (final phase in PdfIndexingPhase.values) {
        final series = reports.where((r) => r.phase == phase).toList();
        expect(series.map((r) => r.processed), [0, 3, 6, 8]);
        expect(series.map((r) => r.total), everyElement(8));
      }
    });
  });

  test('מאה timeouts מתקדמים בשני שלבים בלי להכפיל חילוץ', () {
    fakeAsync((clock) {
      final pages = List.generate(100, (_) => Completer<String?>());
      final calls = <int>[];
      final reports = <PdfIndexingProgress>[];
      ({Map<int, String> texts, int droppedPages})? result;
      IndexingRepository.extractPageTextsWithRetry(
        pageCount: pages.length,
        maxPendingPages: pages.length,
        loadPageText: (index) {
          calls.add(index);
          return pages[index].future;
        },
        beforeEachPage: () async => true,
        progressElapsed: () => clock.elapsed,
        onProgress: (value) => reports.add(value!),
      ).then((value) => result = value);
      clock.elapse(const Duration(seconds: 501));
      expect(reports.last.phase, PdfIndexingPhase.retry);
      expect(reports.last.processed, 0);
      clock.elapse(const Duration(seconds: 500));
      expect(result!.droppedPages, 100);
      expect(calls, List.generate(100, (index) => index));
      for (final phase in PdfIndexingPhase.values) {
        final series = reports.where((r) => r.phase == phase);
        expect(series.map((r) => r.processed), List.generate(101, (i) => i));
        expect(series.map((r) => r.total), everyElement(100));
      }
      for (final page in pages) {
        page.complete(null);
      }
      clock.flushMicrotasks();
    });
  });

  test('retry סופר רק תת קבוצה וסופר null מאוחר פעם אחת', () {
    fakeAsync((clock) {
      final first = Completer<String?>();
      final calls = <int, int>{};
      final reports = <PdfIndexingProgress>[];
      ({Map<int, String> texts, int droppedPages})? result;
      Timer(const Duration(seconds: 6), () => first.complete(null));
      IndexingRepository.extractPageTextsWithRetry(
        pageCount: 3,
        loadPageText: (index) {
          final attempt = calls.update(index, (n) => n + 1, ifAbsent: () => 1);
          if (index == 0 && attempt == 1) return first.future;
          if (index == 1) {
            return Future.delayed(const Duration(seconds: 2), () => 'שני');
          }
          return Future.value('עמוד $index');
        },
        beforeEachPage: () async => true,
        progressElapsed: () => clock.elapsed,
        onProgress: (value) => reports.add(value!),
      ).then((value) => result = value);
      clock.elapse(const Duration(seconds: 8));
      expect(result!.texts.length, 3);
      expect(result!.droppedPages, 0);
      expect(calls, {0: 2, 1: 1, 2: 1});
      final retry = reports.where((r) => r.phase == PdfIndexingPhase.retry);
      expect(retry.map((r) => r.processed), [0, 1]);
      expect(retry.map((r) => r.total), everyElement(1));
    });
  });

  test('ביטול בתחילת retry אינו מציג השלמה שגויה', () {
    fakeAsync((clock) {
      var cancelled = false;
      final reports = <PdfIndexingProgress>[];
      var completed = false;
      ({Map<int, String> texts, int droppedPages})? result;
      IndexingRepository.extractPageTextsWithRetry(
        pageCount: 3,
        loadPageText: (_) async => null,
        beforeEachPage: () async => !cancelled,
        progressElapsed: () => clock.elapsed,
        onProgress: (value) {
          reports.add(value!);
          if (value.phase == PdfIndexingPhase.retry) cancelled = true;
        },
      ).then((value) {
        result = value;
        completed = true;
      });
      clock.flushMicrotasks();
      expect(completed, isTrue);
      expect(result, isNull);
      expect(
        reports.last,
        const PdfIndexingProgress(
          processed: 0,
          total: 3,
          phase: PdfIndexingPhase.retry,
        ),
      );
    });
  });

  test('חיווי עמודים כולל התחלה וסיום בלי אירוע לכל עמוד', () async {
    final progress = <(int, int)>[];
    final result = await IndexingRepository.extractPageTextsWithRetry(
      pageCount: 100,
      loadPageText: (index) async => 'עמוד $index',
      beforeEachPage: () async => true,
      onProgress: (value) => progress.add((value!.processed, value.total)),
    );
    expect(result!.texts.length, 100);
    expect(progress.first, (0, 100));
    expect(progress.last, (100, 100));
    expect(progress.length, lessThan(100));
  });
  test(
    'ביטול בתור מלא עוצר הכנסה אחרי ארבע עבודות',
    () {
      fakeAsync((clock) {
        final pending = List.generate(100, (_) => Completer<String?>());
        final calls = <int>[];
        var cancelled = false;
        var completed = false;
        IndexingRepository.extractPageTextsWithRetry(
          pageCount: 100,
          loadPageText: (index) {
            calls.add(index);
            return pending[index].future;
          },
          beforeEachPage: () async => !cancelled,
        ).then((result) {
          expect(result, isNull);
          completed = true;
        });
        clock.elapse(const Duration(seconds: 21));
        expect(calls, [0, 1, 2, 3]);
        expect(completed, isFalse);
        cancelled = true;
        clock.elapse(const Duration(seconds: 5));
        expect(completed, isTrue);
        for (final call in calls) {
          pending[call].complete('late result');
        }
        clock.flushMicrotasks();
        expect(calls, [0, 1, 2, 3]);
        expect(clock.pendingTimers, isEmpty);
      });
    },
  );

  test('timeout ממתין לאותה עבודת עמוד ומקבל את התוצאה המאוחרת', () {
    fakeAsync((clock) {
      final first = Completer<String?>();
      final calls = <int>[];
      ({Map<int, String> texts, int droppedPages})? result;
      IndexingRepository.extractPageTextsWithRetry(
        pageCount: 2,
        loadPageText: (index) {
          calls.add(index);
          return index == 0 ? first.future : Future.value('עמוד שני');
        },
        beforeEachPage: () async => true,
      ).then((value) => result = value);
      clock.flushMicrotasks();
      clock.elapse(const Duration(seconds: 5));
      expect(calls, [0, 1]);
      expect(result, isNull);
      first.complete('עמוד ראשון');
      clock.flushMicrotasks();
      expect(result!.texts, {0: 'עמוד ראשון', 1: 'עמוד שני'});
      expect(result!.droppedPages, 0);
      expect(calls, [0, 1]);
    });
  });

  test('תור מלא שאינו מתקדם מחזיר שגיאת timeout', () {
    fakeAsync((clock) {
      final pending = List.generate(10, (_) => Completer<String?>());
      final calls = <int>[];
      Object? failure;
      IndexingRepository.extractPageTextsWithRetry(
        pageCount: pending.length,
        loadPageText: (index) {
          calls.add(index);
          return pending[index].future;
        },
        beforeEachPage: () async => true,
      ).then<void>(
        (_) => fail('Expected a timeout'),
        onError: (Object error) {
          failure = error;
        },
      );
      clock.elapse(const Duration(seconds: 25));
      expect(failure, isA<TimeoutException>());
      expect(
        IndexingRepository.classifyPdfExtractionFailureForTesting(
          PdfBook(title: 'ספר תקוע', path: 'stuck.pdf'),
          failure!,
        ).isRetryable,
        isTrue,
      );
      expect(calls, [0, 1, 2, 3]);
      for (final index in calls) {
        pending[index].completeError(StateError('late native failure'));
      }
      clock.flushMicrotasks();
      expect(clock.pendingTimers, isEmpty);
    });
  });

  test('ניסיון חוזר ממתין למקום בתור ומנצל תוצאה מאוחרת', () {
    fakeAsync((clock) {
      final pending = List.generate(4, (_) => Completer<String?>());
      final calls = <int>[];
      ({Map<int, String> texts, int droppedPages})? result;
      IndexingRepository.extractPageTextsWithRetry(
        pageCount: 5,
        loadPageText: (index) {
          calls.add(index);
          if (index == 0) {
            return Future.value(calls.length == 1 ? null : 'ראשון');
          }
          return pending[index - 1].future;
        },
        beforeEachPage: () async => true,
      ).then((value) => result = value);
      clock.elapse(const Duration(seconds: 20));
      expect(calls, [0, 1, 2, 3, 4]);
      for (var i = 0; i < pending.length; i++) {
        pending[i].complete('עמוד ${i + 2}');
      }
      clock.flushMicrotasks();
      expect(calls, [0, 1, 2, 3, 4, 0]);
      expect(result!.texts.values, [
        'ראשון',
        'עמוד 2',
        'עמוד 3',
        'עמוד 4',
        'עמוד 5',
      ]);
      expect(result!.droppedPages, 0);
      expect(clock.pendingTimers, isEmpty);
    });
  });

  test('תוצאה שהושלמה בין הסריקה לחזרה מנוצלת בלי חילוץ נוסף', () {
    fakeAsync((clock) {
      final first = Completer<String?>();
      final second = Completer<String?>();
      final calls = <int>[];
      ({Map<int, String> texts, int droppedPages})? result;
      IndexingRepository.extractPageTextsWithRetry(
        pageCount: 2,
        loadPageText: (index) {
          calls.add(index);
          return index == 0 ? first.future : second.future;
        },
        beforeEachPage: () async => true,
      ).then((value) => result = value);
      clock.flushMicrotasks();
      clock.elapse(const Duration(seconds: 5));
      first.complete('ראשון');
      second.complete('שני');
      clock.flushMicrotasks();
      expect(result!.texts, {0: 'ראשון', 1: 'שני'});
      expect(calls, [0, 1]);
    });
  });

  test('100 עמודים תקועים מוזנקים פעם אחת לעמוד, בלי תור ניסיונות כפול', () {
    fakeAsync((clock) {
      final pending = List.generate(100, (_) => Completer<String?>());
      final calls = <int>[];
      ({Map<int, String> texts, int droppedPages})? result;
      IndexingRepository.extractPageTextsWithRetry(
        pageCount: pending.length,
        maxPendingPages: 100,
        loadPageText: (index) {
          calls.add(index);
          return pending[index].future;
        },
        beforeEachPage: () async => true,
      ).then((value) => result = value);
      clock.flushMicrotasks();
      clock.elapse(const Duration(seconds: 1001));
      expect(result!.droppedPages, 100);
      expect(result!.texts, isEmpty);
      expect(calls, List.generate(100, (index) => index));
      for (final future in pending) {
        future.completeError(StateError('late native failure'));
      }
      clock.flushMicrotasks();
      expect(clock.pendingTimers, isEmpty);
    });
  });

  test('null שהוחזר מהעמוד עצמו עדיין מאפשר ניסיון חוזר', () async {
    var calls = 0;
    final result = await IndexingRepository.extractPageTextsWithRetry(
      pageCount: 1,
      loadPageText: (_) async => ++calls == 1 ? null : 'טקסט',
      beforeEachPage: () async => true,
    );
    expect(calls, 2);
    expect(result!.texts, {0: 'טקסט'});
    expect(result.droppedPages, 0);
  });

  for (final cancelled in [false, true]) {
    test('null מאוחר מאפשר ניסיון חוזר רק בלי ביטול ($cancelled)', () {
      fakeAsync((clock) {
        final first = Completer<String?>();
        var isCancelled = false;
        var completed = false;
        var calls = 0;
        ({Map<int, String> texts, int droppedPages})? result;
        IndexingRepository.extractPageTextsWithRetry(
          pageCount: 1,
          loadPageText: (_) =>
              ++calls == 1 ? first.future : Future.value('טקסט'),
          beforeEachPage: () async => !isCancelled,
        ).then((value) {
          result = value;
          completed = true;
        });
        clock.elapse(const Duration(seconds: 5));
        expect(calls, 1);
        expect(completed, isFalse);

        isCancelled = cancelled;
        first.complete(null);
        clock.flushMicrotasks();

        expect(completed, isTrue);
        expect(calls, cancelled ? 1 : 2);
        if (cancelled) {
          expect(result, isNull);
        } else {
          expect(result!.texts, {0: 'טקסט'});
          expect(result!.droppedPages, 0);
        }
      });
    });
  }

  for (final asynchronous in [false, true]) {
    test('כשל חילוץ נשמר בלי ניסיון חוזר (async=$asynchronous)', () async {
      var calls = 0;
      final failure = StateError('text extraction failed');
      await expectLater(
        IndexingRepository.extractPageTextsWithRetry(
          pageCount: 2,
          loadPageText: (_) {
            calls++;
            if (asynchronous) return Future.error(failure);
            throw failure;
          },
          beforeEachPage: () async => true,
        ),
        throwsA(same(failure)),
      );
      expect(calls, 1);
    });
  }

  test('ביטול אחרי timeout אינו מזניק עמוד נוסף או ניסיון חוזר', () {
    fakeAsync((clock) {
      final pending = Completer<String?>();
      var cancelled = false;
      var completed = false;
      var calls = 0;
      IndexingRepository.extractPageTextsWithRetry(
        pageCount: 100,
        loadPageText: (_) {
          calls++;
          return pending.future;
        },
        beforeEachPage: () async => !cancelled,
      ).then((value) {
        expect(value, isNull);
        completed = true;
      });
      clock.flushMicrotasks();
      cancelled = true;
      clock.elapse(const Duration(seconds: 5));
      expect(completed, isTrue);
      expect(calls, 1);
      pending.complete('תוצאה ישנה');
      clock.flushMicrotasks();
      expect(calls, 1);
    });
  });
}
