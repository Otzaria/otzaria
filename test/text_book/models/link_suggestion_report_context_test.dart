import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/text_book/models/link_suggestion_report_context.dart';

TextBook _book({
  BookSource source = BookSource.official,
  String? filePath,
  String? externalLibraryId,
}) => TextBook(
  id: 7,
  title: 'ספר המקור',
  categoryId: 2,
  source: source,
  filePath: filePath,
  externalLibraryId: externalLibraryId,
  versionTitle: 'מהדורת המקור',
);

void main() {
  test('an unselected paragraph keeps its source and 1-based location', () {
    final captured = LinkSuggestionReportContext.capture(
      book: _book(),
      content: const ['לפני', '<b>קטע המקור</b>', 'אחרי'],
      paragraphIndex: 1,
    )!;
    expect(captured.lines, ['<b>קטע המקור</b>']);
    expect(captured.firstLine, 1);
    expect(captured.lastLine, 1);
    expect(captured.selectedText, isEmpty);
    expect(jsonDecode(captured.sourceIdentity), {
      'kind': 'linkSuggestion',
      'bookId': 7,
      'bookTitle': 'ספר המקור',
      'source': 'o',
      'externalLibraryId': null,
      'categoryId': 2,
      'versionTitle': 'מהדורת המקור',
      'lineStart': 2,
      'lineEnd': 2,
    });
  });

  test(
    'a reverse selection retains both source lines without parsing text',
    () {
      final captured = LinkSuggestionReportContext.capture(
        book: _book(),
        content: const ['לפני', '<b>ראה</b> &lt;שם&gt;', 'המשך המקור', 'אחרי'],
        paragraphIndex: 1,
        selectedText: 'ראה <שם> [א, ב] & המשך',
        lineStart: 2,
        lineEnd: 1,
      )!;
      expect(captured.firstLine, 1);
      expect(captured.lastLine, 2);
      expect(captured.lines, ['<b>ראה</b> &lt;שם&gt;', 'המשך המקור']);
      expect(captured.selectedText, 'ראה <שם> [א, ב] & המשך');
      final identity = jsonDecode(captured.sourceIdentity) as Map;
      expect(identity['lineStart'], 2);
      expect(identity['lineEnd'], 3);
    },
  );

  test('later source mutations cannot alter the captured report', () {
    final book = _book()..author = 'מחבר המקור';
    final content = ['מקור ראשון', 'מקור שני'];
    final captured = LinkSuggestionReportContext.capture(
      book: book,
      content: content,
      paragraphIndex: 0,
      selectedText: 'מקור',
      lineStart: 0,
      lineEnd: 1,
    )!;
    book.author = 'מחבר חדש';
    book.filePath = '/private/replacement.txt';
    content[0] = 'טקסט שהוחלף';
    content.clear();
    expect(captured.book, isNot(same(book)));
    expect(captured.book.author, 'מחבר המקור');
    expect(captured.book.filePath, isNull);
    expect(captured.lines, ['מקור ראשון', 'מקור שני']);
    expect(() => captured.lines.add('תוספת'), throwsUnsupportedError);
  });

  test('a cleared selection ignores an obsolete selection range', () {
    final captured = LinkSuggestionReportContext.capture(
      book: _book(),
      content: const ['לפני', 'הפסקה הנוכחית'],
      paragraphIndex: 1,
      selectedText: ' ',
      lineStart: -100,
      lineEnd: 500,
    )!;
    expect(captured.firstLine, 1);
    expect(captured.lastLine, 1);
    expect(captured.lines, ['הפסקה הנוכחית']);
  });

  test('an unknown selection range keeps the clicked paragraph as context', () {
    final captured = LinkSuggestionReportContext.capture(
      book: _book(),
      content: const ['לפני', 'הפסקה הנוכחית'],
      paragraphIndex: 1,
      selectedText: 'ציטוט המקור',
    )!;
    expect(captured.lines, ['הפסקה הנוכחית']);
    expect(captured.selectedText, 'ציטוט המקור');
    expect(captured.firstLine, 1);
    expect(captured.lastLine, 1);
  });

  for (final index in [-1, 2]) {
    test('an invalid paragraph cannot produce a report: $index', () {
      expect(
        LinkSuggestionReportContext.capture(
          book: _book(),
          content: const ['א', 'ב'],
          paragraphIndex: index,
        ),
        isNull,
      );
    });
  }

  test('an empty reader cannot produce a source snapshot', () {
    expect(
      LinkSuggestionReportContext.capture(
        book: _book(),
        content: const [],
        paragraphIndex: 0,
      ),
      isNull,
    );
  });

  for (final range in [(first: -1, last: 1), (first: 0, last: 2)]) {
    test('an obsolete selection is rejected: $range', () {
      expect(
        LinkSuggestionReportContext.capture(
          book: _book(),
          content: const ['א', 'ב'],
          paragraphIndex: 0,
          selectedText: 'א ב',
          lineStart: range.first,
          lineEnd: range.last,
        ),
        isNull,
      );
    });
  }

  for (final source in [BookSource.user, BookSource.attached('personal')]) {
    test('a personal namespace is not an official source: $source', () {
      expect(
        LinkSuggestionReportContext.capture(
          book: _book(source: source),
          content: const ['טקסט'],
          paragraphIndex: 0,
        ),
        isNull,
      );
    });
  }

  test('a file-backed official-shaped book remains excluded', () {
    expect(
      LinkSuggestionReportContext.capture(
        book: _book(filePath: '/private/book.txt'),
        content: const ['טקסט'],
        paragraphIndex: 0,
      ),
      isNull,
    );
  });

  test('a remote catalogue entry remains excluded', () {
    expect(
      LinkSuggestionReportContext.capture(
        book: _book(externalLibraryId: 'remote-catalogue'),
        content: const ['טקסט'],
        paragraphIndex: 0,
      ),
      isNull,
    );
  });
}
