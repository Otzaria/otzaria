import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/data/book_identity.dart';
import 'package:otzaria/marker/models/marker_book_uid.dart';
import 'package:otzaria/marker/services/marker_book_index.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';

void main() {
  group('markerBookUid', () {
    test('is the catalog key, with the edition like bookmarks', () {
      final book = TextBook(title: 'בראשית', id: 7);
      expect(markerBookUidOf(book), BookIdentity.keyOf(book));
      expect(markerBookUidOf(book), 'id:7');
      expect(
        markerBookUidOf(book.copyWith(versionTitle: 'וילנא')),
        'id:7|version:וילנא',
      );
      expect(
        markerBookUidOf(
          TextBook(title: 'בראשית', id: 7, source: BookSource.user),
        ),
        'uid:7',
      );
    });

    test('splits back into the book key and the edition', () {
      expect(splitMarkerBookUid('id:7|version:וילנא'), (
        uid: 'id:7',
        version: 'וילנא',
      ));
      expect(splitMarkerBookUid('db:my-lib:3'), (
        uid: 'db:my-lib:3',
        version: null,
      ));
    });

    test('only two different stable ids make another book', () {
      expect(markerOtherBook('id:1', 'id:2'), isTrue);
      expect(markerOtherBook('id:1', 'id:1'), isFalse);
      expect(markerOtherBook('בראשית|תורה|txt|/a.txt', 'id:2'), isFalse);
      expect(markerOtherBook(null, 'id:2'), isFalse);
    });
  });

  group('MarkerBookIndex', () {
    final official = TextBook(title: 'בראשית', id: 1);
    final user = TextBook(title: 'בראשית', id: 1, source: BookSource.user);
    final attached = TextBook(
      title: 'בראשית',
      id: 4,
      source: BookSource.attached('lib-a'),
    );
    final pdf = PdfBook(title: 'בראשית', id: 1, path: '/pdf/a.pdf');
    final index = MarkerBookIndex([official, user, attached, pdf]);

    test('finds by uid, and a PDF apart from the text', () {
      expect(index.find('בראשית', 'uid:1'), same(user));
      expect(index.find('בראשית', 'db:lib-a:4'), same(attached));
      expect(index.find('בראשית', 'id:1', pdf: true), same(pdf));
    });

    test('a mark in an edition opens that edition', () {
      final found = index.find('בראשית', 'id:1|version:וילנא');
      expect(found, isA<TextBook>());
      expect((found! as TextBook).versionTitle, 'וילנא');
    });

    test('by title, only a book from the source of the mark', () {
      // הספר האישי יובא מחדש ומספרו השתנה; הכותרת נשארה.
      expect(index.find('בראשית', 'uid:9'), same(user));
      expect(index.find('בראשית', 'db:lib-a:9'), same(attached));
      // מסד מצורף שאינו בספרייה: אין ספר כזה, ולא ספר אחר באותה כותרת.
      expect(index.find('בראשית', 'db:other:9'), isNull);
      expect(index.find('בראשית', null), same(official));
      expect(index.find('שמות', 'id:2'), isNull);
    });
  });
}
