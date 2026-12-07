import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/books.dart';

/// שם התיקייה שבסוף הספרייה לספרי היברובוקס שאין להם מקום בעץ.
const String kHebrewBooksRootTitle = 'ספרי היברובוקס';

/// תגיות קטלוג היברובוקס → קטגוריית-על בספריית אוצריא.
///
/// התגיות של ספר מתארות יחד סיווג אחד, ולכן הכלל הראשון שמתאים מכריע
/// ("אורח חיים|שו"ת" הוא שו"ת). שם מסכת לבדו דו-משמעי ואינו ממופה.
const List<(String, List<String>)> _tagRules = [
  ('תלמוד ירושלמי', ['תלמוד ירושלמי', 'ירושלמי']),
  ('תוספתא', ['תוספתא', 'מהדורת ליברמן']),
  (
    'משנה',
    ['משנה', 'משניות', 'ראשונים על המשנה', 'אחרונים על המשנה', 'אבות'],
  ),
  (
    'תלמוד בבלי',
    [
      'תלמוד בבלי',
      'מסכת',
      'על הש"ס',
      'סוגיות',
      'ראשונים על התלמוד',
      'אחרונים על התלמוד',
    ],
  ),
  (
    'תנ"ך',
    [
      'תנך',
      'תנ"ך',
      'נ"ך',
      'נביאים',
      'כתובים',
      'עה"ת',
      'על התורה',
      'חומש',
      'תורה',
      'בראשית',
      'שמות',
      'ויקרא',
      'במדבר',
      'דברים',
      'חמש מגילות',
      'ראשונים על התנך',
      'אחרונים על התנך',
    ],
  ),
  ('שו"ת', ['שו"ת', 'שות']),
  (
    'הלכה',
    [
      'הלכה',
      'בירורי הלכה',
      'משנה תורה',
      'רמב"ם',
      'רמבם',
      'ריף',
      'יורה דעה',
      'אורח חיים',
      'חושן משפט',
      'אבן העזר',
      'על השו"ע',
      'כשרות',
      'מנהגים',
      'תרי"ג מצוות',
      'כללים',
    ],
  ),
  ('קבלה', ['קבלה', 'זוהר']),
  ('חסידות', ['חסידות', 'חבד', 'ברסלב']),
  ('ספרי מוסר', ['מוסר', 'חיזוק']),
  ('סדר התפילה', ['סידור', 'הגדה של פסח', 'מחזור', 'תפילות', 'פיוטים']),
  ('מדרש', ['מדרש', 'אגדה']),
  ('מחשבת ישראל', ['דרשות', 'השקפה', 'אמונה', 'מחשבה']),
];

final _quotes = RegExp('''['"״׳’”“`]''');

String _titleKey(String title) => title.replaceAll(_quotes, '').trim();

/// קטגוריית-העל לפי תגיות הקטלוג ([Book.topics], מופרדות בפסיק), או null.
String? hebrewBooksTopCategoryForTags(String? topics) {
  if (topics == null || topics.trim().isEmpty) return null;
  final tags = {
    for (final tag in topics.split(','))
      if (tag.trim().isNotEmpty) _titleKey(tag),
  };
  for (final (category, ruleTags) in _tagRules) {
    if (ruleTags.any((tag) => tags.contains(_titleKey(tag)))) return category;
  }
  return null;
}

/// עותק של [library] שבו ספרי היברובוקס המקומיים ממוזגים לעץ, כמו ספרים
/// אישיים במצב "ממוזג". העץ המקורי משותף לאינדוקס ולחיפוש ספר נלווה, ולכן
/// אינו משתנה.
///
/// ספר ממופה לספר אוצריא ([bestOtzariaIdByHebrewBookId]) נכנס לתיקייה של
/// ספר זה; אחרת לקטגוריית-העל לפי תגיותיו; ואם אין — ל-[kHebrewBooksRootTitle].
Library mergeHebrewBooksIntoLibrary(
  Library library,
  List<PdfBook> books,
  Map<int, int> bestOtzariaIdByHebrewBookId,
) {
  if (books.isEmpty) return library;

  final copies = <Category, Category>{};
  Category copyOf(Category category, Category parent) {
    final copy = Category(
      title: category.title,
      pathSegment: category.pathSegment,
      description: category.description,
      shortDescription: category.shortDescription,
      order: category.order,
      subCategories: [],
      books: [...category.books],
      parent: parent,
      isOfficial: category.isOfficial,
    );
    copies[category] = copy;
    for (final sub in category.subCategories) {
      copy.subCategories.add(copyOf(sub, copy));
    }
    return copy;
  }

  final merged = Library(categories: []);
  for (final category in library.subCategories) {
    merged.subCategories.add(copyOf(category, merged));
  }
  merged.offTreeBooks = library.offTreeBooks;

  final officialCategoryById = <int, Category>{};
  void indexOfficial(Category category) {
    for (final book in category.books) {
      final id = book.id;
      if (id != null && book.source.isOfficial && book is! PdfBook) {
        officialCategoryById.putIfAbsent(id, () => copies[category]!);
      }
    }
    category.subCategories.forEach(indexOfficial);
  }

  library.subCategories.forEach(indexOfficial);

  final topByKey = {
    for (final category in merged.subCategories)
      _titleKey(category.title): category,
  };

  Category? root;
  Category rootCategory() => root ??= () {
    final created = Category(
      title: kHebrewBooksRootTitle,
      description: '',
      shortDescription: '',
      order: 1000,
      subCategories: [],
      books: [],
      parent: merged,
    );
    merged.subCategories.add(created);
    return created;
  }();

  for (final book in books) {
    final otzariaId = bestOtzariaIdByHebrewBookId[book.id];
    final tagCategory = hebrewBooksTopCategoryForTags(book.topics);
    final target =
        (otzariaId == null ? null : officialCategoryById[otzariaId]) ??
        (tagCategory == null ? null : topByKey[_titleKey(tagCategory)]) ??
        rootCategory();
    target.books.add(book);
  }
  return merged;
}
