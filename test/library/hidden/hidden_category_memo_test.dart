import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/library/hidden/hidden_library_selection.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/books.dart';

/// סופר כמה פעמים נבנה [path], כדי לוודא שהזיכרון חוסך את בנייתו.
class _CountingCategory extends Category {
  _CountingCategory(String title, Category? parent)
    : super(
        title: title,
        description: '',
        shortDescription: '',
        order: 1,
        subCategories: [],
        books: [],
        parent: parent,
      );

  static int pathCalls = 0;

  @override
  String get path {
    pathCalls++;
    return super.path;
  }
}

void main() {
  late Library library;
  late _CountingCategory tora;
  late _CountingCategory bereshit;
  late _CountingCategory midrash;

  setUp(() {
    library = Library(categories: []);
    final tanach = _CountingCategory('תנ"ך', library);
    tora = _CountingCategory('תורה', tanach);
    bereshit = _CountingCategory('בראשית', tora);
    midrash = _CountingCategory('מדרש', library);
    tanach.subCategories.add(tora);
    tora.subCategories.add(bereshit);
    library.subCategories.addAll([tanach, midrash]);
    _CountingCategory.pathCalls = 0;
  });

  // ספרים מחוץ לעץ: לא נמצאים ב-booksHiddenByCategory, ולכן נבדקים בשרשרת ההורים.
  List<Book> offTreeBooks() => [
    for (var i = 0; i < 50; i++) ...[
      TextBook(title: 'ב$i', category: bereshit),
      TextBook(title: 'ת$i', category: tora),
      TextBook(title: 'מ$i', category: midrash),
      TextBook(title: 'ל$i'),
    ],
  ];

  test('זיכרון קטגוריות נותן תוצאות זהות לבדיקה בלעדיו (issue #7766)', () {
    final hidden = HiddenLibrarySelection(categoryPaths: {tora.path});
    final books = offTreeBooks();
    final without = [for (final b in books) hidden.excludesFromIndex(b)];
    final memo = Expando<bool>();
    final withMemo = [
      for (final b in books) hidden.excludesFromIndex(b, categoryMemo: memo),
    ];

    expect(withMemo, without);
    expect(withMemo.where((h) => h).length, 100);
  });

  test('כל קטגוריה מחשבת את הנתיב שלה פעם אחת בלבד (issue #7766)', () {
    final hidden = HiddenLibrarySelection(categoryPaths: {'/לא-קיים'});
    final memo = Expando<bool>();
    for (final b in offTreeBooks()) {
      expect(hidden.excludesFromIndex(b, categoryMemo: memo), isFalse);
    }
    // ארבע הקטגוריות; שורש הספרייה אינו סופר קריאות.
    expect(_CountingCategory.pathCalls, 4);
  });
}
