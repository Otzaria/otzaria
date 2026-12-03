import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/messages/library_messages.dart';
import 'package:otzaria/indexing/bloc/indexing_state.dart';
import 'package:otzaria/indexing/models/indexing_run_result.dart';

void main() {
  test('התקדמות בתוך PDF משתתפת בשוויון המצב', () {
    const before = IndexingInProgress(pdfPagesProcessed: 1, pdfTotalPages: 100);
    const after = IndexingInProgress(pdfPagesProcessed: 2, pdfTotalPages: 100);
    expect(before, isNot(after));
    final hasBookProgress = IndexingInProgress.bookProgressChanged;
    expect(hasBookProgress(before, after), isFalse);
    expect(hasBookProgress(after, const IndexingInProgress()), isFalse);
    expect(
      hasBookProgress(after, const IndexingInProgress(booksProcessed: 1)),
      isTrue,
    );
    expect(
      hasBookProgress(after, const IndexingInProgress(isFinalizing: true)),
      isTrue,
    );
    expect(hasBookProgress(after, const IndexingComplete()), isTrue);
  });
  const failure = IndexingFailure(
    bookTitle: 'ספר',
    bookPath: 'ext:42',
    kind: IndexingFailureKind.passwordProtected,
    error: 'password',
  );
  const partial = IndexingFailure(
    bookTitle: 'ברכות',
    bookPath: 'ברכות.pdf',
    kind: IndexingFailureKind.partialPdf,
    error: '12 עמודים נשמטו',
  );

  group('IndexingComplete', () {
    test('ברירת המחדל נקייה', () {
      const state = IndexingComplete();

      expect(state.isClean, isTrue);
      expect(state.failures, isEmpty);
    });

    test('חושף השלמה עם כשלים', () {
      const state = IndexingComplete(failures: [failure]);

      expect(state.isClean, isFalse);
      expect(state.failureCount, 1);
    });

    test('אזהרת PDF חלקי אינה נספרת ככשל חוסם', () {
      const state = IndexingComplete(failures: [failure, partial, partial]);

      expect(state.isClean, isFalse);
      expect(state.blockingFailureCount, 1);
      expect(state.warningCount, 2);
    });

    test('הודעת הסיום נוקבת בשם הספר שלא אונדקס (issue #2363)', () {
      expect(
        LibraryMessages.indexingCompleted(const [partial, failure]),
        allOf(
          contains('האינדוקס הושלם'),
          contains('"ספר" שלא אונדקס'),
          isNot(contains('ext:42')),
        ),
      );
      expect(
        LibraryMessages.indexingCompleted(const [
          failure,
          IndexingFailure(
            bookTitle: 'ספר נוסף',
            bookPath: 'other.pdf',
            kind: IndexingFailureKind.pdfUnsupported,
            error: 'format',
          ),
        ]),
        allOf(
          contains('האינדוקס הושלם'),
          contains('2 ספרים שלא אונדקסו'),
          contains('"ספר"'),
          isNot(contains('ext:42')),
        ),
      );
      expect(
        LibraryMessages.indexingCompleted(const [
          IndexingFailure(
            bookTitle: 'ספר שרת',
            bookPath: 'engine.txt',
            kind: IndexingFailureKind.engineWrite,
            error: 'io',
          ),
        ]),
        contains('האינדוקס הסתיים עם 1 בעיות; הספר "ספר שרת" לא אונדקס'),
      );
      expect(
        LibraryMessages.indexingCompleted(const [
          IndexingFailure(
            bookTitle: 'ספר קורס',
            bookPath: 'crash.pdf',
            kind: IndexingFailureKind.crashedApp,
            error: 'crash',
          ),
        ]),
        contains('האינדוקס הסתיים עם 1 בעיות; הספר "ספר קורס" לא אונדקס'),
      );
      expect(
        LibraryMessages.indexingCompleted(const [
          failure,
          IndexingFailure(
            bookTitle: 'ספר שרת',
            bookPath: 'engine.txt',
            kind: IndexingFailureKind.engineWrite,
            error: 'io',
          ),
        ]),
        contains('האינדוקס הסתיים עם 2 בעיות; הספר "ספר" לא אונדקס'),
      );
      expect(LibraryMessages.indexingCompleted(const []), 'האינדוקס הושלם.');
      expect(
        LibraryMessages.indexingCompleted(const [partial]),
        contains('נשמטו עמודים'),
      );
    });

    test('השוויון משתנה כאשר רשימת הכשלים משתנה', () {
      expect(
        const IndexingComplete(),
        isNot(const IndexingComplete(failures: [failure])),
      );
    });
  });
}
