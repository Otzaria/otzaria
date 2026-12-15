import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/library/models/shelf_order.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';

Category _category(
  String title, {
  List<Category> subCategories = const [],
  List<Book> books = const [],
}) {
  final category = Category(
    title: title,
    description: '',
    shortDescription: '',
    order: 999,
    subCategories: List.of(subCategories),
    books: List.of(books),
    parent: null,
  );
  for (final sub in category.subCategories) {
    sub.parent = category;
  }
  return category;
}

TextBook _book(String title, int id, {BookSource? source}) =>
    TextBook(title: title, id: id, source: source ?? BookSource.official);

BookBaseTexts _relations(Map<int, List<int>> basesOf) => BookBaseTexts({
  for (final MapEntry(:key, :value) in basesOf.entries) key: value.toSet(),
});

List<String> _order(
  List<Category> subs,
  List<Book> books,
  BookBaseTexts relations,
) => [
  for (final entry in shelfEntries(
    subs,
    books,
    commentaryFolderBases(subs, books, relations),
  ))
    switch (entry) {
      Category(:final title) => 'תיקייה:$title',
      Book(:final title) => title,
      _ => '?',
    },
];

void main() {
  group('BookBaseTexts', () {
    test('נבנה משורות book_base_text ומדלג על שורה פגומה', () {
      final relations = BookBaseTexts.fromRows([
        {'bookId': 2, 'baseBookId': 1},
        {'bookId': 3, 'baseBookId': 2},
        {'bookId': null, 'baseBookId': 1},
      ]);
      expect(relations.basesOf(2), {1});
      expect(relations.basesOf(3), {1, 2}, reason: 'מפרש על מפרש');
      expect(relations.basesOf(1), isEmpty);
    });

    test('מעגל ביחסים אינו נתקע ואינו מחזיר את הספר עצמו', () {
      final relations = _relations({
        1: [2],
        2: [1],
      });
      expect(relations.basesOf(1), {2});
    });
  });

  group('סדר מדף לפי book_base_text (#6232)', () {
    // ממצא 1: היחס המפורש קובע, לא שם המדף או סוג הגרשיים.
    test('"הגדה של פסח" לפני מפרשיה במדף "הגדה" (כותרת שונה ממדף)', () {
      final haggadah = _book('הגדה של פסח', 1384);
      final edot = _book('הגדה של פסח עדות המזרח', 1383);
      final commentaries = _category(
        'מפרשים',
        books: [
          _book('מרבה לספר על הגדה של פסח', 1363),
          _book('שבלי הלקט על הגדה של פסח', 1368),
        ],
      );
      final relations = _relations({
        1363: [1384],
        1368: [1384],
      });
      expect(
        _order([commentaries], [edot, haggadah], relations),
        ['הגדה של פסח', 'תיקייה:מפרשים', 'הגדה של פסח עדות המזרח'],
        reason: 'ספר היסוד לפני תיקיית המפרשים שלו (#6232)',
      );
    });

    test('גרשיים שונים בין שם הספר לשם המדף אינם משנים', () {
      final saadia = _book('ספר המצוות לרס"ג', 3888);
      final shelf = _category(
        'ספר המצוות לרס״ג',
        subCategories: [
          _category('מפרשים', books: [_book('פירוש רי"פ פערלא', 9001)]),
        ],
        books: [saadia],
      );
      expect(
        _order(
          shelf.subCategories,
          shelf.books,
          _relations({
            9001: [3888],
          }),
        ),
        ['ספר המצוות לרס"ג', 'תיקייה:מפרשים'],
      );
    });

    // ממצא 2: ספר ששמו כשם המדף אינו קופץ מעל תיקיית תקופה.
    test('ספר יסוד לא קופץ לפני "קדומים" שאין בה מפרשים שלו', () {
      final base = _book('ספר יצירה', 10);
      final early = _category('קדומים', books: [_book('ספר אחר', 20)]);
      final commentaries = _category('מפרשים', books: [_book('פירוש', 30)]);
      expect(
        _order(
          [early, commentaries],
          [base],
          _relations({
            30: [10],
          }),
        ),
        ['תיקייה:קדומים', 'ספר יצירה', 'תיקייה:מפרשים'],
      );
    });

    test('בלי יחס מפורש שם זהה למדף אינו משנה את הסדר', () {
      final base = _book('מורה נבוכים', 10);
      final commentaries = _category('מפרשים', books: [_book('פירוש', 30)]);
      expect(
        _order([commentaries], [base], BookBaseTexts.empty),
        ['תיקייה:מפרשים', 'מורה נבוכים'],
      );
    });

    // ממצא 3: זהות הספר כוללת את המסד, לא רק כותרת.
    test('ספר ממסד מצורף באותה כותרת ואותו מזהה לא תופס את מקום היסוד', () {
      final attached = _book(
        'מורה נבוכים',
        10,
        source: BookSource.attached('mylib'),
      );
      final official = _book('מורה נבוכים', 10);
      final commentaries = _category('מפרשים', books: [_book('פירוש', 30)]);
      final entries = shelfEntries(
        [commentaries],
        [attached, official],
        commentaryFolderBases(
          [commentaries],
          [attached, official],
          _relations({
            30: [10],
          }),
        ),
      );
      expect(entries, [same(official), same(commentaries), same(attached)]);
    });

    // ממצא 5: כיסוי חסר.
    test('תיקייה שרק מיעוט ספריה מפרשים נשארת במקומה', () {
      final base = _book('שולחן ערוך', 10);
      final commentaries = _category(
        'מפרשים',
        books: [_book('א', 31), _book('ב', 32), _book('ג', 33)],
      );
      expect(
        _order(
          [commentaries],
          [base],
          _relations({
            31: [10],
          }),
        ),
        ['תיקייה:מפרשים', 'שולחן ערוך'],
        reason: 'נדרש רוב: יותר ממחצית הספרים הרשמיים בתיקייה',
      );
    });

    test('מפרש על מפרש בתת-תיקייה נספר כמפרש של ספר היסוד', () {
      final base = _book('טור', 10);
      final commentaries = _category(
        'מפרשים',
        subCategories: [
          _category(
            'בית יוסף',
            books: [_book('בית יוסף', 31), _book('דרכי משה', 32)],
          ),
          _category('הגהות', books: [_book('הגהות על בית יוסף', 33)]),
        ],
      );
      expect(
        _order(
          [commentaries],
          [_book('ספר אחר', 11), base],
          _relations({
            31: [10],
            32: [10],
            33: [31],
          }),
        ),
        ['טור', 'תיקייה:מפרשים', 'ספר אחר'],
      );
    });

    test('כמה ספרי יסוד לתיקייה אחת שומרים על סדר המדף', () {
      final genesis = _book('בראשית רבה', 1);
      final exodus = _book('שמות רבה', 2);
      final other = _book('ספר שאינו יסוד', 3);
      final commentaries = _category(
        'מפרשים',
        books: [_book('מתנות כהונה', 31), _book('עץ יוסף', 32)],
      );
      expect(
        _order(
          [commentaries],
          [genesis, other, exodus],
          _relations({
            31: [1, 2],
            32: [2],
          }),
        ),
        ['בראשית רבה', 'שמות רבה', 'תיקייה:מפרשים', 'ספר שאינו יסוד'],
      );
    });

    test('ספרים אישיים בתיקייה אינם נספרים ברוב', () {
      final base = _book('חובות הלבבות', 10);
      final commentaries = _category(
        'מפרשים',
        books: [
          _book('מרפא לנפש', 31),
          TextBook(title: 'סיכום אישי', source: BookSource.user),
          TextBook(title: 'עוד סיכום', source: BookSource.user),
        ],
      );
      expect(
        _order(
          [commentaries],
          [base],
          _relations({
            31: [10],
          }),
        ),
        ['חובות הלבבות', 'תיקייה:מפרשים'],
      );
    });

    test('כפילות כותרת: רק הספר שהמפרשים מצהירים עליו מוקדם', () {
      final first = _book('ספר המצוות', 1);
      final second = _book('ספר המצוות', 2);
      final commentaries = _category(
        'מפרשים',
        books: [_book('מגילת אסתר', 31)],
      );
      final entries = shelfEntries(
        [commentaries],
        [first, second],
        commentaryFolderBases(
          [commentaries],
          [first, second],
          _relations({
            31: [2],
          }),
        ),
      );
      expect(entries, [same(second), same(commentaries), same(first)]);
    });

    test('ספר יסוד מופיע רק לפני התיקייה הראשונה של מפרשיו', () {
      final base = _book('תורה', 1);
      final a = _category('ראשונים', books: [_book('רש"י', 31)]);
      final b = _category('אחרונים', books: [_book('אור החיים', 32)]);
      expect(
        _order(
          [a, b],
          [base],
          _relations({
            31: [1],
            32: [1],
          }),
        ),
        ['תורה', 'תיקייה:ראשונים', 'תיקייה:אחרונים'],
      );
    });
  });
}
