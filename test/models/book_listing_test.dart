import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/models/book_listing.dart';
import 'package:otzaria/models/books.dart';

void main() {
  test('ערכי book.unlisted; ערך חסר או לא מוכר הוא ספר רגיל', () {
    expect(BookListing.fromDb(0), BookListing.listed);
    expect(BookListing.fromDb(1), BookListing.unlisted);
    expect(BookListing.fromDb(2), BookListing.unlistedUnsearchable);
    for (final value in [null, 3, -1, '1']) {
      expect(BookListing.fromDb(value), BookListing.listed);
    }
  });

  test('copyWith ו-buildBookForFileType שומרים את הנראות', () {
    final text = buildBookForFileType(
      fileType: 'txt',
      title: 'א',
      path: 'א',
      listing: BookListing.unlisted,
    );
    expect(text.listing, BookListing.unlisted);
    expect((text as TextBook).copyWith().listing, BookListing.unlisted);
    final pdf = buildBookForFileType(
      fileType: 'pdf',
      title: 'א',
      path: '/a.pdf',
      filePath: '/a.pdf',
      listing: BookListing.unlistedUnsearchable,
    );
    expect(pdf.listing, BookListing.unlistedUnsearchable);
  });
}
