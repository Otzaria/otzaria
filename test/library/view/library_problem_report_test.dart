import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/library/view/library_problem_report.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';

void main() {
  test('דיווח כללי פותח טיוטה במאגר הספרייה בלי ספר או מיקום מומצא', () {
    final uri = buildLibraryProblemReportUri(libraryVersion: '2026.11');
    expect(uri.scheme, 'https');
    expect(uri.host, 'github.com');
    expect(uri.path, '/Otzaria/otzaria-library/issues/new');
    expect(uri.queryParameters.keys, unorderedEquals(['title', 'body']));
    expect(uri.queryParameters['title'], 'בעיה בספרייה');
    final body = uri.queryParameters['body']!;
    expect(body, contains('היקף הדיווח: הספרייה כולה'));
    expect(body, contains('גרסת הספרייה: 2026.11'));
    expect(body, isNot(contains('קישור לספר:')));
    expect(body, isNot(contains('lineNumber')));
    expect(body, isNot(contains('index=')));
  });

  test('עברית, גרשיים, &, # ושורה חדשה נשמרים בפרמטרים המקודדים', () {
    const title = 'שו״ת "אור & תורה" #3\nמהדורה חדשה';
    final uri = buildLibraryProblemReportUri(
      book: TextBook(title: title, id: 17),
      libraryVersion: 'v1&x#y',
    );
    expect(uri.hasFragment, isFalse);
    expect(uri.queryParameters['title'], 'בעיה בספר: $title');
    expect(uri.queryParameters['body'], contains('שם הספר: $title'));
    expect(uri.queryParameters['body'], contains('גרסת הספרייה: v1&x#y'));
    expect(Uri.parse(uri.toString()).queryParameters, uri.queryParameters);
  });

  for (final version in [null, '', 'unknown']) {
    test('גרסה לא זמינה אינה מונעת דיווח: $version', () {
      final uri = buildLibraryProblemReportUri(libraryVersion: version);
      expect(uri.queryParameters['body'], contains('גרסת הספרייה: לא ידועה'));
    });
  }

  for (final source in [
    BookSource.official,
    BookSource.user,
    BookSource.attached('ספרים-פרטיים'),
  ]) {
    for (final pdf in [false, true]) {
      test('קישור לפי מזהה ומקור מפורש: ${source.wireKey}, pdf=$pdf', () {
        final Book book = pdf
            ? PdfBook(
                title: 'ספר',
                id: 17,
                source: source,
                path: '/private/a.pdf',
              )
            : TextBook(
                title: 'ספר',
                id: 17,
                source: source,
                filePath: '/private/a.txt',
              );
        final body = buildLibraryProblemReportUri(book: book)
            .queryParameters['body']!;
        final link = Uri.parse(body.split('קישור לספר: ').last.trim());
        expect(link.scheme, 'otzaria');
        expect(link.host, 'open');
        expect(link.path, pdf ? '/pdf/17' : '/book/17');
        expect(link.queryParameters['source'], switch (source) {
          OfficialBookSource() => null,
          UserBookSource() => 'user',
          AttachedBookSource(:final slug) => 'db:$slug',
        });
        expect(link.queryParameters, isNot(contains('index')));
        expect(body, isNot(contains('/private/')));
        expect(
          body,
          contains(switch (source) {
            OfficialBookSource() => 'הספרייה הרשמית',
            UserBookSource() => 'ספר אישי',
            AttachedBookSource() => 'ספרייה מצורפת',
          }),
        );
      });
    }
  }

  for (final id in [null, 0, -1]) {
    for (final pdf in [false, true]) {
      test('ספר בלי מזהה חיובי מקבל שם בלבד: $id, pdf=$pdf', () {
        final Book book = pdf
            ? PdfBook(
                title: 'ספר אישי',
                id: id,
                path: '/private/a.pdf',
                source: BookSource.user,
              )
            : TextBook(
                title: 'ספר אישי',
                id: id,
                filePath: '/private/a.txt',
                source: BookSource.user,
              );
        final body = buildLibraryProblemReportUri(book: book)
            .queryParameters['body']!;
        expect(body, contains('שם הספר: ספר אישי'));
        expect(body, contains('מקור הספר: ספר אישי'));
        expect(body, isNot(contains('otzaria://')));
        expect(body, isNot(contains('/private/')));
      });
    }
  }

  for (final book in <Book>[
    ExternalLibraryBook(title: 'קטלוג', id: 17, link: 'https://example.com/17'),
    TextBook(title: 'קטלוג', id: 17, externalLibraryId: 'foreign-catalog'),
    PdfBook(
      title: 'קטלוג',
      id: 17,
      path: '/private/a.pdf',
      externalLibraryId: 'foreign-catalog',
    ),
  ]) {
    test('קטלוג חיצוני אינו מקבל זהות רשמית בטעות: ${book.runtimeType}', () {
      final body = buildLibraryProblemReportUri(book: book)
          .queryParameters['body']!;
      expect(body, contains('מקור הספר: קטלוג חיצוני'));
      expect(body, isNot(contains('otzaria://')));
      expect(body, isNot(contains('/private/')));
    });
  }

  test('בניית הדיווח אינה קוראת תוכן או מצרפת נתיב מקומי', () {
    final uri = buildLibraryProblemReportUri(book: _UnreadableBook());
    final body = uri.queryParameters['body']!;
    expect(body, contains('שם הספר: תוכן פרטי'));
    expect(body, isNot(contains('/private/')));
  });
}

class _UnreadableBook extends TextBook {
  _UnreadableBook()
    : super(
        title: 'תוכן פרטי',
        filePath: '/private/name.txt',
        source: BookSource.user,
      );

  @override
  Future<String> get text =>
      throw StateError('אין לקרוא תוכן עבור טיוטת דיווח');
}
