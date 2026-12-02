import 'dart:collection';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/library/utils/shelf_entries.dart';
import 'package:otzaria/models/books.dart';

Category _folder(String title, int order) => Category(
  title: title,
  description: '',
  shortDescription: '',
  order: order,
  subCategories: [],
  books: [],
  parent: null,
);

Category _shelf() => _folder('מדף', 0);

String _label(ShelfEntry entry) => switch (entry) {
  ShelfFolder(:final category) => 'תיקייה:${category.title}',
  ShelfBook(:final book) => 'ספר:${book.title}',
};

List<String> _order(
  Category parent,
  List<Category> folders,
  List<Book> books,
) => orderShelfEntries(
  parent: parent,
  subCategories: folders,
  books: books,
).map(_label).toList();

/// רשימת ספרים שסופרת כמה פעמים קראו לה, כמו בבדיקת ה-10,000 של החלונית.
class _CountingBooks extends ListBase<Book> {
  _CountingBooks(this._length);

  final int _length;
  int reads = 0;

  @override
  int get length => _length;

  @override
  set length(int _) => throw UnsupportedError('read only');

  @override
  Book operator [](int index) {
    reads++;
    return TextBook(title: 'ספר $index', order: index + 1);
  }

  @override
  void operator []=(int index, Book value) =>
      throw UnsupportedError('read only');
}

void main() {
  group('orderShelfEntries', () {
    test('ספר היסוד של המדף לפני התיקיות שאחריו בסדר הספרייה '
        '(אלשיך: תורה, נביאים, כתובים)', () {
      expect(
        _order(
          _shelf(),
          [_folder('נביאים', 10), _folder('כתובים', 15)],
          [TextBook(title: 'תורת משה - אלשיך', order: 1)],
        ),
        ['ספר:תורת משה - אלשיך', 'תיקייה:נביאים', 'תיקייה:כתובים'],
      );
    });

    test('תיקייה שהסדר שלה קודם לספרים נשארת לפניהם', () {
      expect(
        _order(
          _shelf(),
          [_folder('סדר זרעים', 5), _folder('סדר מועד', 10)],
          [TextBook(title: 'ספר בסוף', order: 29)],
        ),
        ['תיקייה:סדר זרעים', 'תיקייה:סדר מועד', 'ספר:ספר בסוף'],
      );
    });

    test('שזירה: תיקייה בין ספרים לפי הסדר שלה', () {
      expect(
        _order(
          _shelf(),
          [_folder('בעל', 15)],
          [
            TextBook(title: 'ראשון', order: 5),
            TextBook(title: 'אחרון', order: 20),
          ],
        ),
        ['ספר:ראשון', 'תיקייה:בעל', 'ספר:אחרון'],
      );
    });

    test('ערך שלילי הוא בסוף: "מפרשים" אחרי הספר שהיא מפרשת (#649)', () {
      expect(
        _order(
          _shelf(),
          [_folder('מפרשים', -5)],
          [TextBook(title: 'בראשית רבה', order: 999)],
        ),
        ['ספר:בראשית רבה', 'תיקייה:מפרשים'],
      );
    });

    test('בשוויון ספר קודם לתיקייה', () {
      expect(
        _order(
          _shelf(),
          [_folder('תיקייה', 999)],
          [TextBook(title: 'ספר', order: 999)],
        ),
        ['ספר:ספר', 'תיקייה:תיקייה'],
      );
    });

    test('הסדר הפנימי של כל רשימה נשמר, גם בשוויון', () {
      expect(
        _order(
          _shelf(),
          [_folder('ת1', 999), _folder('ת2', 999)],
          [
            TextBook(title: 'ס1', order: 999),
            TextBook(title: 'ס2', order: 999),
          ],
        ),
        ['ספר:ס1', 'ספר:ס2', 'תיקייה:ת1', 'תיקייה:ת2'],
      );
    });

    test('רק תיקיות, רק ספרים וריק', () {
      expect(_order(_shelf(), [_folder('א', 1)], []), ['תיקייה:א']);
      expect(_order(_shelf(), [], [TextBook(title: 'ב', order: 1)]), ['ספר:ב']);
      expect(_order(_shelf(), [], []), isEmpty);
    });

    test('בשורש הספרייה התיקיות נשארות לפני הספרים', () {
      expect(
        _order(
          Library(categories: []),
          [_folder('תיקייה', 500)],
          [TextBook(title: 'ספר', order: 1)],
        ),
        ['תיקייה:תיקייה', 'ספר:ספר'],
      );
    });

    test('אינה קוראת את כל הספרים כדי להציג כמה שורות (#4766)', () {
      final books = _CountingBooks(10000);
      final entries = orderShelfEntries(
        parent: _shelf(),
        subCategories: [_folder('תיקייה', 5000)],
        books: books,
      );

      expect(entries.length, 10001);
      expect(_label(entries[0]), 'ספר:ספר 0');
      expect(_label(entries[4999]), 'ספר:ספר 4999');
      expect(_label(entries[5000]), 'תיקייה:תיקייה');
      expect(_label(entries[5001]), 'ספר:ספר 5000');
      expect(_label(entries[10000]), 'ספר:ספר 9999');
      expect(books.reads, lessThan(60));
    });
  });
}
