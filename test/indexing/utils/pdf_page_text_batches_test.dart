import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/indexing/utils/pdf_page_text_batches.dart';

/// worker מזויף: כל מנה מחזירה עד [perBatch] עמודים ונרשמת ב-[calls].
PdfPageTextBatches _batches(
  int pageCount,
  List<(int, int)> calls, {
  int perBatch = 1 << 30,
}) => PdfPageTextBatches(pageCount, (first, end) async {
  calls.add((first, end));
  return [for (var i = first; i < end && i < first + perBatch; i++) 'עמוד $i'];
});

void main() {
  test('מנה אחת משרתת עמודים רצופים בלי קריאת worker נוספת', () async {
    final calls = <(int, int)>[];
    final batches = _batches(10, calls, perBatch: 4);
    addTearDown(batches.close);
    for (var i = 0; i < 10; i++) {
      expect(await batches.textOf(i), 'עמוד $i');
    }
    expect(calls, [(0, 10), (4, 10), (8, 10)]);
  });

  test('עמוד שממתין למנה רצה מצטרף אליה במקום להזניק שנייה', () async {
    final calls = <(int, int)>[];
    final running = Completer<List<String>>();
    final batches = PdfPageTextBatches(3, (first, end) {
      calls.add((first, end));
      return calls.length == 1 ? running.future : Future.value(['ג']);
    });
    addTearDown(batches.close);
    // כמו הלולאה אחרי timeout: העמוד הבא מתבקש בזמן שהמנה עדיין רצה.
    final first = batches.textOf(0);
    final second = batches.textOf(1);
    await pumpEventQueue();
    expect(calls, [(0, 3)]);
    running.complete(['א', 'ב']);
    expect(await first, 'א');
    expect(await second, 'ב');
    expect(await batches.textOf(2), 'ג');
    expect(calls, [(0, 3), (2, 3)]);
  });

  test('ניסיון חוזר לעמוד שכבר כוסה מחלץ רק אותו', () async {
    final calls = <(int, int)>[];
    final batches = _batches(5, calls);
    addTearDown(batches.close);
    for (var i = 0; i < 5; i++) {
      expect(await batches.textOf(i), 'עמוד $i');
    }
    expect(await batches.textOf(2), 'עמוד 2');
    expect(calls, [(0, 5), (2, 3)]);
  });

  test('אחרי ביטול תוצאה מאוחרת נזרקת ואין קריאות worker חדשות', () async {
    final running = Completer<List<String>>();
    var calls = 0;
    final batches = PdfPageTextBatches(2, (_, _) {
      calls++;
      return running.future;
    });
    addTearDown(batches.close);
    final page = batches.textOf(0);
    await pumpEventQueue();
    batches.cancel();
    running.complete(['מאוחר', 'מאוחר']);
    expect(await page, isNull);
    expect(await batches.textOf(1), isNull);
    expect(calls, 1);
  });

  test('סגירה מסתיימת רק אחרי שהמנה הרצה חזרה מה-worker', () async {
    final running = Completer<List<String>>();
    final batches = PdfPageTextBatches(1, (_, _) => running.future);
    final page = batches.textOf(0);
    await pumpEventQueue();
    var closed = false;
    final closing = batches.close().then((_) => closed = true);
    await pumpEventQueue();
    expect(closed, isFalse);
    running.complete(['מאוחר']);
    await closing;
    expect(await page, isNull);
  });

  test('כשל worker מגיע למי שהזניק את המנה, וממתין אחר מנסה שוב', () async {
    final failure = StateError('worker');
    final calls = <(int, int)>[];
    final running = Completer<List<String>>();
    final batches = PdfPageTextBatches(2, (first, end) {
      calls.add((first, end));
      return calls.length == 1 ? running.future : Future.value(['ב']);
    });
    addTearDown(batches.close);
    final first = batches.textOf(0);
    final second = batches.textOf(1);
    await pumpEventQueue();
    running.completeError(failure);
    await expectLater(first, throwsA(same(failure)));
    expect(await second, 'ב');
    expect(calls, [(0, 2), (1, 2)]);
  });

  test('עמוד מחוץ למסמך נדחה בלי לפנות ל-worker', () async {
    final calls = <(int, int)>[];
    final batches = _batches(2, calls);
    addTearDown(batches.close);
    await expectLater(batches.textOf(2), throwsRangeError);
    expect(calls, isEmpty);
  });
}
