import 'package:otzaria/indexing/models/pdf_indexing_progress.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/indexing/bloc/indexing_state.dart';
import 'package:otzaria/indexing/indexing_work_status.dart';

void main() {
  group('indexingWorkStatusItem', () {
    test('שלב החזרה מציג מכנה של העמודים הממתינים בלבד', () {
      final item = indexingWorkStatusItem(
        const IndexingInProgress(
          booksProcessed: 7,
          totalBooks: 12,
          pdfPagesProcessed: 2,
          pdfTotalPages: 5,
          pdfPhase: PdfIndexingPhase.retry,
        ),
        onTogglePause: () {},
        onToggleEconomy: () {},
      );
      expect(item.detail, 'התקדמות: 7/12 · ניסיון חוזר לחילוץ PDF: 2/5 עמודים');
      expect(item.progress, closeTo(7 / 12, 0.001));
    });
    test('חיווי PDF מציג עמודים בלי להחליף את התקדמות הספרים', () {
      final item = indexingWorkStatusItem(
        const IndexingInProgress(
          booksProcessed: 7,
          totalBooks: 12,
          pdfPagesProcessed: 23,
          pdfTotalPages: 120,
        ),
        onTogglePause: () {},
        onToggleEconomy: () {},
      );
      expect(item.detail, 'התקדמות: 7/12 · חילוץ PDF ברקע: 23/120 עמודים');
      expect(item.progress, closeTo(7 / 12, 0.001));
    });
    const running = IndexingInProgress(
      booksProcessed: 25,
      totalBooks: 100,
      isCreatingIndex: true,
    );

    test('ריצה רגילה: הודעה, התקדמות ושני לחצנים', () {
      final item = indexingWorkStatusItem(
        running,
        onTogglePause: () {},
        onToggleEconomy: () {},
      );

      expect(item.id, kIndexingWorkStatusId);
      expect(item.message, 'התוכנה בתהליך אינדוקס');
      expect(item.detail, 'התקדמות: 25/100');
      expect(item.progress, 0.25);
      expect(item.actions.map((a) => a.label), ['השהה', 'מצב חסכוני']);
      expect(item.actions.every((a) => !a.emphasized), isTrue);
    });

    test('במצב מושהה: הודעת השהיה ולחצן "המשך"', () {
      final item = indexingWorkStatusItem(
        const IndexingInProgress(
          booksProcessed: 25,
          totalBooks: 100,
          isCreatingIndex: true,
          isPaused: true,
        ),
        onTogglePause: () {},
        onToggleEconomy: () {},
      );

      expect(item.message, 'האינדוקס מושהה');
      expect(item.actions.first.label, 'המשך');
    });

    test('מצב חסכוני פעיל מודגש (tonal)', () {
      final item = indexingWorkStatusItem(
        const IndexingInProgress(
          booksProcessed: 25,
          totalBooks: 100,
          isCreatingIndex: true,
          isEconomy: true,
        ),
        onTogglePause: () {},
        onToggleEconomy: () {},
      );

      expect(item.actions.last.emphasized, isTrue);
    });

    test('הלחצנים מפעילים את ה-callbacks שסופקו', () {
      var pauseTaps = 0;
      var economyTaps = 0;
      final item = indexingWorkStatusItem(
        running,
        onTogglePause: () => pauseTaps++,
        onToggleEconomy: () => economyTaps++,
      );

      item.actions.first.onPressed();
      item.actions.last.onPressed();
      expect(pauseTaps, 1);
      expect(economyTaps, 1);
    });

    test('שלב האיחוד: הודעה נפרדת, בלי מונה ובלי לחצנים', () {
      final item = indexingWorkStatusItem(
        const IndexingInProgress(
          booksProcessed: 100,
          totalBooks: 100,
          isCreatingIndex: true,
          isFinalizing: true,
        ),
        onTogglePause: () {},
        onToggleEconomy: () {},
      );

      expect(item.message, 'מסיים ומאחד את קבצי האינדקס');
      expect(item.detail, isNot(contains('100/100')));
      expect(item.progress, isNull);
      expect(item.actions, isEmpty);
    });

    test('שלב הבדיקה: הודעת בדיקה, התקדמות ולחצן השהיה בלבד', () {
      final item = indexingWorkStatusItem(
        const IndexingInProgress(
          booksProcessed: 40,
          totalBooks: 80,
          isScanning: true,
        ),
        onTogglePause: () {},
        onToggleEconomy: () {},
      );

      expect(item.message, 'בודק אילו ספרים דורשים עדכון באינדקס');
      expect(item.detail, 'התקדמות: 40/80');
      expect(item.progress, 0.5);
      expect(item.actions.map((a) => a.label), ['השהה']);
    });

    test('שלב הבדיקה מושהה: הודעת השהיה ולחצן "המשך"', () {
      final item = indexingWorkStatusItem(
        const IndexingInProgress(
          booksProcessed: 40,
          totalBooks: 80,
          isScanning: true,
          isPaused: true,
        ),
        onTogglePause: () {},
        onToggleEconomy: () {},
      );

      expect(item.message, 'בדיקת הספרים מושהית');
      expect(item.actions.first.label, 'המשך');
    });

    test('סה"כ אפס: אין progress דטרמיניסטי', () {
      final item = indexingWorkStatusItem(
        const IndexingInProgress(isCreatingIndex: true),
        onTogglePause: () {},
        onToggleEconomy: () {},
      );

      expect(item.progress, isNull);
    });
  });
}
